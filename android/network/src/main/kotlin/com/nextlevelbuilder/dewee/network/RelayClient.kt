package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatAbortResult
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelayMeta
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceList
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.channels.ProducerScope
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.channels.trySendBlocking
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.sse.EventSource
import okhttp3.sse.EventSourceListener
import okhttp3.sse.EventSources

/** Supplies the current access token; implemented by the auth module's session. */
interface AccessTokenSource {
    /** A valid access token, refreshing first when it is about to expire; null when signed out. */
    suspend fun accessToken(): String?

    /** Called after the server rejected [rejected]; returns a fresh token or null when signed out. */
    suspend fun refreshAfterUnauthorized(rejected: String): String?
}

@Serializable
data class ChatTurn(
    /** Null only for the turn that hands a setup card's answer to the agent. */
    val message: String? = null,
    @SerialName("agent_key") val agentKey: String? = null,
    @SerialName("session_key") val sessionKey: String? = null,
    /** Files uploaded with [ChatFilesRelay.uploadChatFile], sent back as the server answered them. */
    val media: List<ChatMediaRef>? = null,
    @SerialName("setup_action_id") val setupActionId: String? = null,
) {
    init {
        require((message == null) != (setupActionId == null)) { "a turn carries a message or a setup action" }
        require(media == null || media.size in 1..ChatFiles.MAX_UPLOADS_PER_MESSAGE) { "too many files in one message" }
    }
}

/** `POST /workspaces/{id}/chat/history`: one page of one own chat, read forward from [cursor]. */
@Serializable
data class ChatHistoryRequest(
    @SerialName("session_key") val sessionKey: String,
    val cursor: String? = null,
    val limit: Int? = null,
)

/** `POST /workspaces/{id}/chat/abort`: stops the named chat's run, and only that one. */
@Serializable
data class ChatAbortRequest(
    @SerialName("session_key") val sessionKey: String,
    @SerialName("run_id") val runId: String? = null,
)

/**
 * An open chat stream and the request id it was sent with, so a failure that arrives as a frame
 * (`chat.error`, `chat.stopped`) still has an id a person can copy for support. The request is
 * sent when [events] is collected; cancelling the collection closes the stream.
 */
class ChatStreamHandle(val requestId: String, val events: Flow<ChatStreamEvent>)

/** What a client reads before it opens a workspace; the app has one reader of these. */
interface WorkspaceRelay {
    /** Public server check; sent without a token. */
    suspend fun meta(): RelayMeta

    suspend fun workspaces(): WorkspaceList

    suspend fun capabilities(workspaceId: String): WorkspaceCapabilities
}

/** The relay routes the chat screens use; [RelayClient] is the production implementation. */
interface ChatRelay {
    suspend fun sessions(workspaceId: String, limit: Int = 20, offset: Int = 0): ChatSessionList

    suspend fun chatHistory(workspaceId: String, request: ChatHistoryRequest): ChatHistoryPage

    suspend fun chatAbort(workspaceId: String, request: ChatAbortRequest): ChatAbortResult

    fun openChatStream(workspaceId: String, turn: ChatTurn): ChatStreamHandle
}

/** Member routes of the client relay. Each route group has its own file; chat and its stream are here. */
class RelayClient private constructor(
    private val transport: RelayTransport,
    private val tokens: AccessTokenSource,
    private val calls: MemberCalls,
) : WorkspaceRelay,
    ChatRelay,
    ChatFilesRelay by ChatFilesRoutes(calls),
    SetupActionsRelay by SetupActionRoutes(calls),
    DevBoxRelay by DevBoxRoutes(calls),
    AccountRelay by AccountRoutes(calls),
    InboxRelay by InboxRoutes(calls),
    WorkRelay by WorkRoutes(calls),
    WorkspaceDataRelay by WorkspaceDataRoutes(calls),
    WorkspaceControlRelay by WorkspaceControlRoutes(calls),
    AgentAdminRelay by AgentAdminRoutes(calls),
    IntegrationRelay by IntegrationRoutes(calls),
    AutomationRelay by AutomationRoutes(calls),
    RoomRelay by RoomRoutes(calls) {
    constructor(transport: RelayTransport, tokens: AccessTokenSource) :
        this(transport, tokens, MemberCalls(transport, tokens))

    override suspend fun meta(): RelayMeta =
        transport.call(transport.request(transport.url("meta")).get().build(), RelayMeta.serializer())

    override suspend fun workspaces(): WorkspaceList =
        calls.get(calls.url("workspaces"), WorkspaceList.serializer())

    override suspend fun capabilities(workspaceId: String): WorkspaceCapabilities =
        calls.get(calls.workspaceUrl(workspaceId, "capabilities"), WorkspaceCapabilities.serializer())

    /** `GET /workspaces/{id}/sessions`: the member's own app chats, one page. */
    override suspend fun sessions(workspaceId: String, limit: Int, offset: Int): ChatSessionList =
        calls.get(
            calls.workspaceUrl(workspaceId, "sessions").with("limit" to limit, "offset" to offset),
            ChatSessionList.serializer(),
        )

    override suspend fun chatHistory(workspaceId: String, request: ChatHistoryRequest): ChatHistoryPage =
        calls.post(
            calls.workspaceUrl(workspaceId, "chat", "history"),
            jsonBody(ChatHistoryRequest.serializer(), request),
            ChatHistoryPage.serializer(),
        )

    override suspend fun chatAbort(workspaceId: String, request: ChatAbortRequest): ChatAbortResult =
        calls.post(
            calls.workspaceUrl(workspaceId, "chat", "abort"),
            jsonBody(ChatAbortRequest.serializer(), request),
            ChatAbortResult.serializer(),
        )

    /**
     * Streams one chat turn. The flow completes after the terminal frame; a stream that closes
     * without one emits [ChatStreamEvent.closedWithoutEnd]. HTTP and network failures before the
     * stream opens are thrown as [RelayError]. A 401 before the stream opens refreshes the sign-in
     * once and reopens the stream, the same as the other member routes.
     */
    fun chatStream(workspaceId: String, turn: ChatTurn): Flow<ChatStreamEvent> = openChatStream(workspaceId, turn).events

    /**
     * Same as [chatStream], also returning the request id. The first attempt and the one reopened
     * after a refresh carry the same id, so the id shown in an error is the one the server logged.
     */
    override fun openChatStream(workspaceId: String, turn: ChatTurn): ChatStreamHandle {
        val requestId = RequestTracingInterceptor.newRequestId()
        return ChatStreamHandle(requestId, streamFlow(workspaceId, turn, requestId))
    }

    private fun streamFlow(workspaceId: String, turn: ChatTurn, requestId: String): Flow<ChatStreamEvent> = callbackFlow {
        val url = calls.workspaceUrl(workspaceId, "chat", "stream")
        val json = RelayJson.json.encodeToString(ChatTurn.serializer(), turn)
        val source = AtomicReference<EventSource?>(null)

        fun open(token: String, mayRefresh: Boolean) {
            val request = transport.request(url)
                .header(RequestTracingInterceptor.REQUEST_ID, requestId)
                .header("Accept", "text/event-stream")
                .header("Authorization", "Bearer $token")
                .post(json.toRequestBody(RelayTransport.JSON))
                .build()
            val listener = streamListener(request, this) { rejectedWith401 ->
                if (!mayRefresh) return@streamListener false
                launch {
                    try {
                        val fresh = tokens.refreshAfterUnauthorized(rejectedWith401) ?: throw RelayError.SignedOut()
                        // The refresh may outlive a person who left; their turn must not be sent then.
                        ensureActive()
                        open(fresh, mayRefresh = false)
                    } catch (e: RelayError) {
                        channel.close(e)
                    }
                }
                true
            }
            source.getAndSet(EventSources.createFactory(transport.http).newEventSource(request, listener))?.cancel()
            if (!isActive) source.get()?.cancel()
        }

        open(tokens.accessToken() ?: throw RelayError.SignedOut(), mayRefresh = true)
        awaitClose { source.get()?.cancel() }
    }

    /**
     * Forwards one event-source attempt into [scope]. [onUnauthorized] receives the rejected token
     * on a 401 before any event and returns true when it takes over (refresh and reopen).
     */
    private fun streamListener(
        request: Request,
        scope: ProducerScope<ChatStreamEvent>,
        onUnauthorized: (rejected: String) -> Boolean,
    ): EventSourceListener = with(scope) {
        val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
        val sentToken = request.header("Authorization").orEmpty().removePrefix("Bearer ")
        var ended = false
        var opened = false
        object : EventSourceListener() {
            override fun onOpen(eventSource: EventSource, response: Response) {
                opened = true
            }

            override fun onEvent(eventSource: EventSource, id: String?, type: String?, data: String) {
                if (ended) return
                val event = ChatStreamEvent.decode(type, data)
                trySendBlocking(event)
                if (event.isTerminal) {
                    ended = true
                    eventSource.cancel()
                    channel.close()
                }
            }

            override fun onClosed(eventSource: EventSource) {
                if (!ended) {
                    ended = true
                    trySendBlocking(ChatStreamEvent.closedWithoutEnd())
                }
                channel.close()
            }

            override fun onFailure(eventSource: EventSource, t: Throwable?, response: Response?) {
                if (ended) {
                    channel.close()
                    return
                }
                ended = true
                if (t !is java.io.IOException && response?.code == 401 && onUnauthorized(sentToken)) return
                val error = when {
                    // Once the stream opened the Gateway holds the turn; before that, only a failure
                    // that provably never left the device means the turn was not sent.
                    t is java.io.IOException ->
                        RelayError.Network(requestId, t, opened || RelayError.Network.mayHaveReachedServer(t))
                    response != null && !response.isSuccessful -> RelayTransport.errorOf(response)
                    // Answered 2xx but not as an event stream.
                    response != null -> RelayError.Malformed(requestId, t)
                    else -> RelayError.Network(requestId, t ?: IllegalStateException("stream failed"))
                }
                channel.close(error)
            }
        }
    }
}
