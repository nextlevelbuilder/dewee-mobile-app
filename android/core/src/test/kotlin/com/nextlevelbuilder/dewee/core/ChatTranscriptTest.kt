package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatTranscriptTest {
    private fun page(cursor: String, next: String, vararg messages: Pair<String, String>, reset: Boolean = false): ChatHistoryPage {
        val items = messages.mapIndexed { index, (role, content) ->
            ChatHistoryMessage(id = "m${cursor.toInt() + index}", role = role, content = content, createdAt = "2026-12-15T00:00:00Z")
        }
        return ChatHistoryPage(sessionKey = "s", cursor = cursor, nextCursor = next, reset = reset, messages = items)
    }

    @Test
    fun historyShowsUserAndAssistantButNotToolOutput() {
        val fixture = RelayJson.json.decodeFromString(ChatHistoryPage.serializer(), ConformanceSuite.read("fixtures/http/chat-history-ok.json"))
        val transcript = ChatTranscript()
        assertTrue(transcript.applyHistory(fixture))
        assertEquals(listOf("m0", "m3"), transcript.messages.map { it.id })
        assertEquals(listOf(ChatMessage.Role.USER, ChatMessage.Role.ASSISTANT), transcript.messages.map { it.role })
        assertEquals("4", transcript.nextCursor)
    }

    @Test
    fun streamingTurnThenHistoryFollowReplacesLocalCopies() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "0"))
        transcript.beginTurn("Hi")
        assertTrue(transcript.isStreaming)
        transcript.apply(ChatStreamEvent.Delta("Hel"))
        transcript.apply(ChatStreamEvent.Delta("lo"))
        assertEquals("Hello", transcript.messages.last().content)
        transcript.apply(ChatStreamEvent.Completed("Hello."))
        assertEquals(ChatMessage.Delivery.SENT, transcript.messages.last().delivery)
        assertFalse(transcript.isStreaming)

        assertTrue(transcript.applyHistory(page("0", "2", "user" to "Hi", "assistant" to "Hello.")))
        assertEquals(listOf("m0", "m1"), transcript.messages.map { it.id })
        assertTrue(transcript.messages.all { it.delivery == ChatMessage.Delivery.STORED })
    }

    @Test
    fun repeatedPageIsNotDuplicated() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "1", "user" to "Hi"))
        transcript.applyHistory(page("0", "1", "user" to "Hi"))
        assertEquals(1, transcript.messages.size)
    }

    @Test
    fun resetReplacesStoredMessages() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "1", "user" to "Old"))
        transcript.applyHistory(page("5", "6", "user" to "New", reset = true))
        assertEquals(listOf("New"), transcript.messages.map { it.content })
    }

    @Test
    fun stoppedTurnKeepsPartialReply() {
        val transcript = ChatTranscript()
        transcript.beginTurn("Hi")
        transcript.apply(ChatStreamEvent.Delta("Part"))
        transcript.endTurn(stopped = true)
        assertEquals(ChatMessage.Delivery.STOPPED, transcript.messages.last().delivery)
        assertEquals("Part", transcript.messages.last().content)
        assertEquals(ChatMessage.Delivery.SENT, transcript.messages.first().delivery)
    }

    @Test
    fun stoppedReplySurvivesHistoryWithoutAStoredReply() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "0"))
        transcript.beginTurn("Hi")
        transcript.apply(ChatStreamEvent.Delta("Part"))
        transcript.endTurn(stopped = true)
        transcript.applyHistory(page("0", "1", "user" to "Hi"))
        assertEquals(listOf("Hi", "Part"), transcript.messages.map { it.content })
        transcript.applyHistory(page("1", "2", "assistant" to "Part, stored"))
        assertEquals(listOf("Hi", "Part, stored"), transcript.messages.map { it.content })
    }

    @Test
    fun stoppedTurnWithoutReplyDropsEmptyBubble() {
        val transcript = ChatTranscript()
        transcript.beginTurn("Hi")
        transcript.endTurn(stopped = true)
        assertEquals(listOf("Hi"), transcript.messages.map { it.content })
    }

    @Test
    fun failedTurnIsMarkedNotConfirmedAndCanBeDropped() {
        val transcript = ChatTranscript()
        val first = transcript.beginTurn("Hi")
        transcript.apply(ChatStreamEvent.Delta("Part"))
        transcript.endTurn(stopped = false)
        assertEquals(listOf(ChatMessage.Delivery.NOT_CONFIRMED, ChatMessage.Delivery.NOT_CONFIRMED), transcript.messages.map { it.delivery })
        val second = transcript.beginTurn("Second")
        transcript.endTurn(stopped = false)
        transcript.dropUnconfirmedTurn(first)
        assertEquals("only that turn goes", listOf("Second"), transcript.messages.map { it.content })
        assertFalse(transcript.showsUnconfirmed(first))
        assertTrue(transcript.showsUnconfirmed(second))
    }

    @Test
    fun onlyTheNamedTurnIsMarkedNotSent() {
        val transcript = ChatTranscript()
        transcript.beginTurn("Outcome unknown")
        transcript.endTurn(stopped = false)
        val unsent = transcript.beginTurn("Never left")
        transcript.endTurn(stopped = false)
        transcript.markNotSent(unsent)
        assertTrue("still on screen", transcript.showsUnconfirmed(unsent))
        assertEquals(
            listOf(ChatMessage.Delivery.NOT_CONFIRMED, ChatMessage.Delivery.NOT_SENT),
            transcript.messages.map { it.delivery },
        )
    }

    @Test
    fun turnThatWasNotSentCanBeDropped() {
        val transcript = ChatTranscript()
        val id = transcript.beginTurn("Hi")
        transcript.endTurn(stopped = false)
        transcript.markNotSent(id)
        transcript.dropUnconfirmedTurn(id)
        assertTrue(transcript.messages.isEmpty())
    }

    @Test
    fun deliveredTurnIsNeverMarkedNotSent() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "1", "user" to "Stored"))
        transcript.markNotSent(transcript.messages.single().id)
        assertEquals(listOf(ChatMessage.Delivery.STORED), transcript.messages.map { it.delivery })
    }

    @Test
    fun followWithoutUserMessageReportsTurnNotLanded() {
        val transcript = ChatTranscript()
        transcript.applyHistory(page("0", "0"))
        assertFalse(transcript.applyHistory(page("0", "1", "assistant" to "Only a reply")))
    }
}
