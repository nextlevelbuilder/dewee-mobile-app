package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertEquals
import org.junit.Test

class ArrivedTurnsTest {
    private fun turn(id: String, text: String, before: Int = 0, settled: Boolean = false) =
        SentTurn(text, before, settled = settled, id = id)

    private fun arrived(stored: List<String>, vararg turns: SentTurn) = ArrivedTurns.among(stored, turns.toList())

    @Test
    fun eachStoredMessageCountsForOneTurn() {
        assertEquals(1, arrived(listOf("Hi"), turn("a", "Hi"), turn("b", "Hi")).size)
        assertEquals(setOf("a", "b"), arrived(listOf("Hi", "Hi"), turn("a", "Hi"), turn("b", "Hi")))
        assertEquals("the older one is not this turn's", emptySet<String>(), arrived(listOf("Hi"), turn("a", "Hi", before = 1)))
    }

    @Test
    fun shortMessageIsNotFoundInsideAnotherOnesWords() {
        assertEquals(setOf("b"), arrived(listOf("ok then"), turn("a", "ok"), turn("b", "ok then")))
        assertEquals(setOf("b"), arrived(listOf("[today] ok then"), turn("a", "ok"), turn("b", "ok then")))
        assertEquals(setOf("b"), arrived(listOf("[today] ok  then"), turn("a", "ok"), turn("b", "ok then", settled = true)))
        assertEquals(setOf("a", "b"), arrived(listOf("[today] ok", "[today] ok then"), turn("a", "ok"), turn("b", "ok then")))
    }

    @Test
    fun shortenedChatIsJudgedByItsNewestMessages() {
        assertEquals(emptySet<String>(), arrived(listOf("ok", "other"), turn("a", "ok", before = 3)))
        assertEquals(setOf("a", "b"), arrived(listOf("sum", "ok", "more"), turn("a", "ok", before = 4), turn("b", "more", before = 4)))
        assertEquals(setOf("b"), arrived(listOf("ok", "other", "more"), turn("a", "ok", before = 4), turn("b", "more", before = 4)))
    }
}
