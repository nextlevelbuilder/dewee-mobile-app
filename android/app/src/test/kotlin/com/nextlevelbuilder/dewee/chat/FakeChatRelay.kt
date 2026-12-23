package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatAbortResult
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.network.ChatAbortRequest
import com.nextlevelbuilder.dewee.network.ChatHistoryRequest
import com.nextlevelbuilder.dewee.network.ChatRelay
import com.nextlevelbuilder.dewee.network.ChatStreamHandle
import com.nextlevelbuilder.dewee.network.ChatTurn
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.DeserializationStrategy

/**
 * Test relay: answers are queued per route, and every chat stream stays open until the test feeds
 * or finishes it, so two chats can be replying at the same time. Records what was sent and which
 * streams their consumer cancelled. Test-only.
 */
class FakeChatRelay : ChatRelay {
    private val replies = mutableMapOf<String, ArrayDeque<Result<Any>>>()
    private val streams = mutableListOf<Channel<ChatStreamEvent>>()
    private val streamFailures = ArrayDeque<Throwable>()

    val historyRequests = mutableListOf<ChatHistoryRequest>()
    val abortRequests = mutableListOf<ChatAbortRequest>()
    val streamTurns = mutableListOf<ChatTurn>()
    val streamRequestIds = mutableListOf<String>()
    val cancelled = mutableSetOf<Int>()

    /** While set, history reads wait for it, to order a late answer after other work. */
    var historyGate: CompletableDeferred<Unit>? = null
    var heldHistoryReads = 0
        private set

    /** Where the last answered history page ended. */
    private var historyEnd: String? = null

    val openedStreams: Int get() = streams.size

    fun reply(route: String, value: Any) {
        replies.getOrPut(route) { ArrayDeque() }.addLast(Result.success(value))
    }

    fun fail(route: String, error: Throwable) {
        replies.getOrPut(route) { ArrayDeque() }.addLast(Result.failure(error))
    }

    fun history(json: String) = reply(HISTORY, RelayJson.json.decodeFromString(ChatHistoryPage.serializer(), json))

    /** Makes the next stream fail before any frame (for example offline, or refused). */
    fun failNextStream(error: Throwable) {
        streamFailures.addLast(error)
    }

    fun feed(index: Int, event: ChatStreamEvent) {
        streams[index].trySend(event)
    }

    /** Feeds a shared `.sse` fixture, decoded by the same frame rules as the real stream. */
    fun feedSse(index: Int, text: String) {
        for (block in text.replace("\r\n", "\n").split("\n\n")) {
            if (block.isBlank()) continue
            var event: String? = null
            val data = StringBuilder()
            for (line in block.lines()) {
                if (line.startsWith("event:")) {
                    event = line.removePrefix("event:").trim()
                } else if (line.startsWith("data:")) {
                    if (data.isNotEmpty()) data.append('\n')
                    data.append(line.removePrefix("data:").trimStart())
                }
            }
            feed(index, ChatStreamEvent.decode(event, data.toString()))
        }
    }

    /** Closes a stream without a terminal frame. */
    fun finish(index: Int) {
        streams[index].close()
    }

    fun releaseHistory() {
        val gate = historyGate
        historyGate = null
        gate?.complete(Unit)
    }

    @Suppress("UNCHECKED_CAST")
    private fun <T> next(route: String): T {
        val answer = replies[route]?.removeFirstOrNull()
            ?: throw RelayError.Server(503, "no_fake_reply", "", null, "req-missing-$route")
        return answer.getOrThrow() as T
    }

    override suspend fun sessions(workspaceId: String, limit: Int, offset: Int): ChatSessionList = next(SESSIONS)

    override suspend fun chatHistory(workspaceId: String, request: ChatHistoryRequest): ChatHistoryPage {
        historyRequests += request
        historyGate?.let { gate ->
            heldHistoryReads += 1
            gate.await()
        }
        // Like the relay: reading on from the end of a history answers an empty page that stays there.
        val cursor = request.cursor
        if (replies[HISTORY].isNullOrEmpty() && cursor != null && cursor == historyEnd) {
            return ChatHistoryPage("s", cursor, cursor, reset = false, messages = emptyList())
        }
        return next<ChatHistoryPage>(HISTORY).also { historyEnd = it.nextCursor }
    }

    override suspend fun chatAbort(workspaceId: String, request: ChatAbortRequest): ChatAbortResult {
        abortRequests += request
        return next(ABORT)
    }

    override fun openChatStream(workspaceId: String, turn: ChatTurn): ChatStreamHandle {
        streamTurns += turn
        val requestId = "req-stream-${streamTurns.size}"
        streamRequestIds += requestId
        val failure = streamFailures.removeFirstOrNull()
        if (failure != null) return ChatStreamHandle(requestId, flow { throw failure })
        val index = streams.size
        val channel = Channel<ChatStreamEvent>(Channel.UNLIMITED)
        streams += channel
        return ChatStreamHandle(
            requestId,
            flow {
                try {
                    for (event in channel) emit(event)
                } catch (e: CancellationException) {
                    cancelled += index
                    throw e
                }
            },
        )
    }

    companion object {
        const val SESSIONS = "sessions"
        const val HISTORY = "chat/history"
        const val ABORT = "chat/abort"

        private val conformanceDir = File(requireNotNull(System.getProperty("dewee.conformanceDir")))

        fun read(file: String): String = File(conformanceDir, file).readText()

        fun <T> fixture(file: String, deserializer: DeserializationStrategy<T>): T =
            RelayJson.json.decodeFromString(deserializer, read(file))
    }
}
