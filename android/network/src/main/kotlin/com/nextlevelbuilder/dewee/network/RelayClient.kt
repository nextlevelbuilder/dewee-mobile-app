package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatAbortResult
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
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
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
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
    val message: String,
    @SerialName("agent_key") val agentKey: String? = null,
    @SerialName("session_key") val sessionKey: String? = null,
)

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

/** The relay routes the chat screens use; [RelayClient] is the production implementation. */
interface ChatRelay {
    suspend fun workspaces(): WorkspaceList

    suspend fun capabilities(workspaceId: String): WorkspaceCapabilities

    suspend fun sessions(workspaceId: String, limit: Int = 20, offset: Int = 0): ChatSessionList

    suspend fun chatHistory(workspaceId: String, request: ChatHistoryRequest): ChatHistoryPage

    suspend fun chatAbort(workspaceId: String, request: ChatAbortRequest): ChatAbortResult

    fun openChatStream(workspaceId: String, turn: ChatTurn): ChatStreamHandle
}

/** Member routes of the client relay. */
class RelayClient(
    private val transport: RelayTransport,
    private val tokens: AccessTokenSource,
) : ChatRelay {
    /** Public server check; sent without a token. */
    suspend fun meta(): RelayMeta =
        transport.call(transport.request(transport.url("meta")).get().build(), RelayMeta.serializer())

    override suspend fun workspaces(): WorkspaceList =
        authorized(WorkspaceList.serializer(), transport.url("workspaces"), body = null)

    override suspend fun capabilities(workspaceId: String): WorkspaceCapabilities =
        authorized(WorkspaceCapabilities.serializer(), transport.url("workspaces", requireId(workspaceId), "capabilities"), body = null)

    /** `GET /workspaces/{id}/sessions`: the member's own app chats, one page. */
    override suspend fun sessions(workspaceId: String, limit: Int, offset: Int): ChatSessionList {
        val url = transport.url("workspaces", requireId(workspaceId), "sessions").newBuilder()
            .addQueryParameter("limit", limit.toString())
            .addQueryParameter("offset", offset.toString())
            .build()
        return authorized(ChatSessionList.serializer(), url, body = null)
    }

    override suspend fun chatHistory(workspaceId: String, request: ChatHistoryRequest): ChatHistoryPage =
        authorized(
            ChatHistoryPage.serializer(),
            transport.url("workspaces", requireId(workspaceId), "chat", "history"),
            body = RelayJson.json.encodeToString(ChatHistoryRequest.serializer(), request),
        )

    override suspend fun chatAbort(workspaceId: String, request: ChatAbortRequest): ChatAbortResult =
        authorized(
            ChatAbortResult.serializer(),
            transport.url("workspaces", requireId(workspaceId), "chat", "abort"),
            body = RelayJson.json.encodeToString(ChatAbortRequest.serializer(), request),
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
        val url = transport.url("workspaces", requireId(workspaceId), "chat", "stream")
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
                        open(fresh, mayRefresh = false)
                    } catch (e: RelayError) {
                        channel.close(e)
                    }
                }
                true
            }
            source.getAndSet(EventSources.createFactory(transport.http).newEventSource(request, listener))?.cancel()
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

    /** A GET (no [body]) or a JSON POST with the bearer token; a 401 refreshes once and repeats. */
    private suspend fun <T> authorized(deserializer: DeserializationStrategy<T>, url: HttpUrl, body: String?): T {
        val token = tokens.accessToken() ?: throw RelayError.SignedOut()
        return try {
            transport.call(authorizedRequest(url, body, token), deserializer)
        } catch (e: RelayError.Server) {
            if (e.status != 401) throw e
            val fresh = tokens.refreshAfterUnauthorized(token) ?: throw RelayError.SignedOut()
            transport.call(authorizedRequest(url, body, fresh), deserializer)
        }
    }

    private fun authorizedRequest(url: HttpUrl, body: String?, token: String): Request {
        val builder = transport.request(url).header("Authorization", "Bearer $token")
        if (body == null) builder.get() else builder.post(body.toRequestBody(RelayTransport.JSON))
        return builder.build()
    }

    private fun requireId(id: String): String {
        require(id.isNotBlank() && id.length <= 128) { "Invalid workspace id." }
        return id
    }
}
