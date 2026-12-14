package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.ConformanceSuite
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Every SSE fixture of the golden suite through the real OkHttp event-source path. An accepted
 * stream ends with a valid terminal frame and renders nothing it dropped; a rejected one either
 * ends in a [ChatStreamEvent.Violation] or drops the offending ui_action card, and in both cases
 * the same field the shared validator names is the cause.
 */
class SseConformanceTest {
    private suspend fun play(file: String): List<ChatStreamEvent> {
        val relay = FakeRelay()
        relay.on(
            "workspaces/ws_synthetic_0001/chat/stream",
            FakeRelay.Answer.Body(200, ConformanceSuite.read(file), contentType = "text/event-stream"),
        )
        return RelayClient(relay.transport(), StaticTokens("synthetic-access-token"))
            .chatStream("ws_synthetic_0001", ChatTurn("Xin chào"))
            .toList()
    }

    @Test
    fun everyStreamFixtureMatchesItsExpectation() = runBlocking {
        val streams = ConformanceSuite.entries.filter { it.file.startsWith("fixtures/sse/") }
        assertTrue("the suite has SSE fixtures", streams.size >= 10)
        streams.forEach { entry ->
            val events = play(entry.file)
            val last = events.lastOrNull()
            val dropped = events.filterIsInstance<ChatStreamEvent.ToolCall>().mapNotNull { it.droppedUiAction }
            if (entry.accepted) {
                assertTrue("${entry.file}: ends with $last", last != null && last.isTerminal && last !is ChatStreamEvent.Violation)
                assertTrue("${entry.file}: dropped $dropped", dropped.isEmpty())
            } else {
                val blamed = ConformanceSuite.blamedField(requireNotNull(entry.expectError))
                val violation = (last as? ChatStreamEvent.Violation)?.detail.orEmpty()
                assertTrue(
                    "${entry.file}: expected '$blamed' as the cause, got $events",
                    ConformanceSuite.blames(violation, blamed) || blamed in dropped,
                )
                val rendered = events.filterIsInstance<ChatStreamEvent.ToolCall>().mapNotNull { it.uiAction }
                assertTrue("${entry.file}: rendered a rejected card", blamed !in dropped || rendered.isEmpty())
            }
        }
    }
}
