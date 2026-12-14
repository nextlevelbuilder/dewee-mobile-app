package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatStreamEventTest {
    @Test
    fun decodesKnownFrames() {
        assertEquals(
            ChatStreamEvent.Started("run_1", "sess_1"),
            ChatStreamEvent.decode("chat.started", """{"run_id":"run_1","session_key":"sess_1","extra":1}"""),
        )
        assertEquals(ChatStreamEvent.Delta("hi"), ChatStreamEvent.decode("message.delta", """{"delta":"hi"}"""))
        assertEquals(ChatStreamEvent.Stopped, ChatStreamEvent.decode("chat.stopped", "{}"))
        assertTrue(ChatStreamEvent.decode("message.completed", "{}").isTerminal)
    }

    @Test
    fun errorFrameKeepsRecoveryAndAcceptedTurn() {
        val event = ChatStreamEvent.decode(
            "chat.error",
            """{"code":"runtime_unavailable","message":"later","recovery_action":"retry","turn_accepted":true}""",
        )
        assertEquals(ChatStreamEvent.Failed("runtime_unavailable", "later", "retry", true), event)
        assertTrue(event.isTerminal)
    }

    @Test
    fun typeMayComeFromThePayload() {
        assertEquals(ChatStreamEvent.Delta("x"), ChatStreamEvent.decode(null, """{"type":"message.delta","delta":"x"}"""))
    }

    @Test
    fun unknownEventIsIgnoredNotFatal() {
        val event = ChatStreamEvent.decode("tool.call.started", """{"anything":true}""")
        assertEquals(ChatStreamEvent.Ignored("tool.call.started"), event)
        assertFalse(event.isTerminal)
    }

    @Test
    fun malformedFrameEndsTheStreamSafely() {
        val event = ChatStreamEvent.decode("message.delta", "{not json")
        assertTrue(event is ChatStreamEvent.Failed && event.code == "malformed_frame" && event.turnAccepted)
    }
}
