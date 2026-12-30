package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RelayWriteRulesTest {
    private fun choice(multi: Boolean) = InteractionChoice(
        "Tone", "", multi,
        listOf(InteractionOption("a", "Friendly", ""), InteractionOption("b", "Formal", "")),
    )

    @Test
    fun aChoiceSendsOnlyWhatItOffers() {
        assertEquals("b", choice(multi = false).response(listOf("b")))
        assertNull(choice(multi = false).response(listOf("a", "b")))
        assertEquals("a,b", choice(multi = true).response(listOf("b", "a")))
        assertNull(choice(multi = true).response(listOf("a", "c")))
        assertNull(choice(multi = true).response(emptyList()))
        assertEquals(listOf("Friendly", "Formal"), choice(multi = true).labels("a,b"))
        assertEquals(emptyList<String>(), choice(multi = true).labels("a,c"))
    }

    @Test
    fun aTypedLimitIsNeverGuessedAt() {
        assertEquals(12_500_000L, CapAmounts.costMicros("12,5"))
        assertEquals(12_050_000L, CapAmounts.costMicros(" 12.05 "))
        listOf("1.000", "1,000.00", "0", "-1", "", "$5").forEach { assertNull(it, CapAmounts.costMicros(it)) }
        assertEquals(2000L, CapAmounts.tokens("2000"))
        listOf("2.000", "0", "1e3").forEach { assertNull(it, CapAmounts.tokens(it)) }
    }

    @Test
    fun anAttachmentOpensOnlyThroughAFilePath() {
        fun open(path: String?) = ChatAttachment("application/pdf", ChatFileKind.DOCUMENT, "a.pdf", 1, path).openable?.openablePath
        assertEquals("/v1/files/~ref/sealed/attachment", open("/v1/files/~ref/sealed/attachment"))
        assertNull(open(null))
        assertNull(open("https://elsewhere.example/file"))
    }
}
