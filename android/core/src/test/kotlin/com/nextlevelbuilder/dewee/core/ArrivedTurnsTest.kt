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
    fun onlyTheSameWordsAreTheSameMessage() {
        assertEquals(setOf("b"), arrived(listOf("ok then"), turn("a", "ok"), turn("b", "ok then")))
        assertEquals("another message may hold its words", emptySet<String>(), arrived(listOf("ok, send it"), turn("a", "ok")))
        assertEquals(setOf("a", "b"), arrived(listOf("ok", "ok then"), turn("a", "ok"), turn("b", "ok then")))
    }

    @Test
    fun spacingLineEndsAndAccentCompositionDoNotMatter() {
        assertEquals(setOf("a"), arrived(listOf("One\nTwo three"), turn("a", "One\r\n\r\nTwo  three ")))
        assertEquals(setOf("a"), arrived(listOf("ch\u00E0o"), turn("a", "cha\u0300o")))
    }

    @Test
    fun messageTheGatewayShortenedDidArrive() {
        val notice = "\n\n[System: Message was truncated from 40000 to 32000 characters due to size limit. Please ask the user to send shorter messages.]"
        val long = "Một hai ba ".repeat(3000)
        assertEquals(setOf("a"), arrived(listOf(long.take(20_001) + notice), turn("a", long)))
        assertEquals("a letter cut in half", setOf("a"), arrived(listOf(long.take(20_001) + "\uFFFD" + notice), turn("a", long)))
        assertEquals("other words", emptySet<String>(), arrived(listOf("Bốn " + long.take(20_001) + notice), turn("a", long)))
        assertEquals("without the notice it is another message", emptySet<String>(), arrived(listOf(long.take(20_001)), turn("a", long)))
    }

    @Test
    fun messageShortenedBetweenALetterAndItsAccentDidArrive() {
        val notice = "\n\n[System: Message was truncated from 40000 to 32000 characters due to size limit.]"
        assertEquals(setOf("a"), arrived(listOf("Xin cha$notice"), turn("a", "Xin cha\u0300o")))
    }

    @Test
    fun shortenedMessageThatCouldBeEitherOfTwoIsTakenForNeither() {
        val notice = "\n\n[System: Message was truncated from 40000 to 32000 characters due to size limit.]"
        val first = turn("a", "The same start. First question")
        val second = turn("b", "The same start. Second question")
        val stored = "The same start.$notice"
        assertEquals(emptySet<String>(), arrived(listOf(stored), first, second))
        assertEquals(setOf("a", "b"), arrived(listOf(stored, stored), first, second))
        assertEquals("the settled one is known to be there", setOf("a"), arrived(listOf(stored), first.copy(settled = true), second))
        assertEquals("the later one came after it", setOf("a"), arrived(listOf(stored), first, second.copy(messagesBefore = 1)))
    }

    @Test
    fun settledMessageTakesItsOwnStoredOneFirst() {
        assertEquals(setOf("b"), arrived(listOf("Hi"), turn("a", "Hi"), turn("b", "Hi", settled = true)))
    }

    @Test
    fun shortenedChatIsJudgedByItsNewestMessages() {
        assertEquals(emptySet<String>(), arrived(listOf("ok", "other"), turn("a", "ok", before = 3)))
        assertEquals(setOf("a", "b"), arrived(listOf("sum", "ok", "more"), turn("a", "ok", before = 4), turn("b", "more", before = 4)))
        assertEquals(setOf("b"), arrived(listOf("ok", "other", "more"), turn("a", "ok", before = 4), turn("b", "more", before = 4)))
    }
}
