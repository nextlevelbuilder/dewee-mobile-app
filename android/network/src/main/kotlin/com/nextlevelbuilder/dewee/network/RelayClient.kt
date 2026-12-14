package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.RelayMeta
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceList
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.channels.trySendBlocking
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.serialization.DeserializationStrategy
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
    val message: String,
    @SerialName("agent_key") val agentKey: String? = null,
    @SerialName("session_key") val sessionKey: String? = null,
)

/** Member routes of the client relay used by the walking skeleton. */
class RelayClient(
    private val transport: RelayTransport,
    private val tokens: AccessTokenSource,
) {
    /** Public server check; sent without a token. */
    suspend fun meta(): RelayMeta =
        transport.call(transport.request(transport.url("meta")).get().build(), RelayMeta.serializer())

    suspend fun workspaces(): WorkspaceList = authorizedGet(WorkspaceList.serializer(), "workspaces")

    suspend fun capabilities(workspaceId: String): WorkspaceCapabilities =
        authorizedGet(WorkspaceCapabilities.serializer(), "workspaces", requireId(workspaceId), "capabilities")

    /**
     * Streams one chat turn. The flow completes after the terminal frame; a stream that closes
     * without one emits [ChatStreamEvent.closedWithoutEnd]. HTTP and network failures before the
     * stream opens are thrown as [RelayError].
     */
    fun chatStream(workspaceId: String, turn: ChatTurn): Flow<ChatStreamEvent> = callbackFlow {
        val token = tokens.accessToken() ?: throw RelayError.SignedOut()
        val body = RelayJson.json.encodeToString(ChatTurn.serializer(), turn).toRequestBody(RelayTransport.JSON)
        val request = transport.request(transport.url("workspaces", requireId(workspaceId), "chat", "stream"))
            .header("Accept", "text/event-stream")
            .header("Authorization", "Bearer $token")
            .post(body)
            .build()
        val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
        var ended = false
        val listener = object : EventSourceListener() {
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
                val error = when {
                    t is java.io.IOException -> RelayError.Network(requestId, t)
                    response != null && !response.isSuccessful -> RelayTransport.errorOf(response)
                    // Answered 2xx but not as an event stream.
                    response != null -> RelayError.Malformed(requestId, t)
                    else -> RelayError.Network(requestId, t ?: IllegalStateException("stream failed"))
                }
                channel.close(error)
            }
        }
        val source = EventSources.createFactory(transport.http).newEventSource(request, listener)
        awaitClose { source.cancel() }
    }

    private suspend fun <T> authorizedGet(deserializer: DeserializationStrategy<T>, vararg segments: String): T {
        val url = transport.url(*segments)
        val token = tokens.accessToken() ?: throw RelayError.SignedOut()
        return try {
            transport.call(withBearer(transport.request(url).get(), token), deserializer)
        } catch (e: RelayError.Server) {
            if (e.status != 401) throw e
            val fresh = tokens.refreshAfterUnauthorized(token) ?: throw RelayError.SignedOut()
            transport.call(withBearer(transport.request(url).get(), fresh), deserializer)
        }
    }

    private fun withBearer(builder: Request.Builder, token: String): Request =
        builder.header("Authorization", "Bearer $token").build()

    private fun requireId(id: String): String {
        require(id.isNotBlank() && id.length <= 128) { "Invalid workspace id." }
        return id
    }
}
