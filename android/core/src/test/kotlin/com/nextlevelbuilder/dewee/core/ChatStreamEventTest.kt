package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatStreamEventTest {
    @Test
    fun decodesKnownFrames() {
        assertEquals(
            ChatStreamEvent.Started("run_1", "sess_1", "super-agent"),
            ChatStreamEvent.decode("chat.started", """{"run_id":"run_1","session_key":"sess_1","agent_key":"super-agent","extra":1}"""),
        )
        assertEquals(ChatStreamEvent.Delta("hi"), ChatStreamEvent.decode("message.delta", """{"delta":"hi"}"""))
        assertEquals("a fragment without text adds none", ChatStreamEvent.Delta(""), ChatStreamEvent.decode("message.delta", "{}"))
        assertEquals(ChatStreamEvent.Stopped, ChatStreamEvent.decode("chat.stopped", "{}"))
        val completed = ChatStreamEvent.decode(
            "message.completed",
            """{"message":{"role":"assistant","content":"done","created_at":"2026-12-15T00:00:00Z"}}""",
        )
        assertEquals(ChatStreamEvent.Completed("done"), completed)
        assertTrue(completed.isTerminal)
    }

    @Test
    fun errorFrameKeepsRecoveryAndAcceptedTurn() {
        val event = ChatStreamEvent.decode(
            "chat.error",
            """{"code":"runtime_unavailable","recovery_action":"wait_and_retry","turn_accepted":true,"retry_after_seconds":5}""",
        )
        assertEquals(ChatStreamEvent.Failed("runtime_unavailable", RecoveryAction.WAIT_AND_RETRY, true, 5), event)
    }

    @Test
    fun unknownAndDotlessEventsAreSkippedWithoutParsing() {
        assertEquals(ChatStreamEvent.Skipped("future.event"), ChatStreamEvent.decode("future.event", "not json at all"))
        assertEquals(ChatStreamEvent.Skipped("message"), ChatStreamEvent.decode(null, """{"delta":"x"}"""))
        assertEquals(ChatStreamEvent.Skipped("ping"), ChatStreamEvent.decode("ping", "{"))
    }

    @Test
    fun brokenKnownFramesEndTheStream() {
        assertEquals(ChatStreamEvent.Violation("message.delta: data is not JSON"), ChatStreamEvent.decode("message.delta", "{\"delta\":"))
        val wrongRole = ChatStreamEvent.decode("message.completed", """{"message":{"role":"user","content":"x","created_at":"t"}}""")
        assertTrue(wrongRole is ChatStreamEvent.Violation && wrongRole.isTerminal)
    }

    @Test
    fun unknownOrMissingRecoveryActionStillEndsTheStreamAndOffersNothingSpecial() {
        val unknown = ChatStreamEvent.decode("chat.error", """{"code":"x","recovery_action":"open_url","turn_accepted":true}""")
        assertEquals(ChatStreamEvent.Failed("x", RecoveryAction.UNKNOWN, true, null), unknown)
        assertTrue(unknown.isTerminal)
        val bare = ChatStreamEvent.decode("chat.error", """{"message":"The run failed."}""")
        assertEquals(ChatStreamEvent.Failed("", RecoveryAction.UNKNOWN, false, null), bare)
    }

    @Test
    fun uiActionCardIsKeptOnlyWhenEveryClosedCheckPasses() {
        val card = """{"schema":"dewee.ui-action.v1","id":"a","kind":"handoff","status":"pending","title":"t","payload":{},"created_at":"c","expires_at":"e"}"""
        val ok = ChatStreamEvent.decode("tool.call.completed", """{"tool_call":{"name":"n"},"ui_action":$card}""")
        assertTrue(ok is ChatStreamEvent.ToolCall && ok.uiAction?.kind == "handoff" && ok.droppedUiAction == null)

        val unknownKind = ChatStreamEvent.decode("tool.call.completed", """{"tool_call":{},"ui_action":${card.replace("handoff", "run_shell_now")}}""")
        assertTrue(unknownKind is ChatStreamEvent.ToolCall && unknownKind.uiAction == null && unknownKind.droppedUiAction == "kind")
        assertFalse(unknownKind.isTerminal)
    }

    @Test
    fun startedFrameWithoutAgentKeyIsAViolation() {
        val event = ChatStreamEvent.decode("chat.started", """{"run_id":"r","session_key":"s"}""")
        assertTrue(event is ChatStreamEvent.Violation)
        assertNull((event as? ChatStreamEvent.Started)?.agentKey)
    }
}
