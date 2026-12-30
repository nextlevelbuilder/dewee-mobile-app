package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.chat.ConsentStorage
import com.nextlevelbuilder.dewee.core.AiProcessor
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the privacy screen relies on: an answer can be taken back, for one workspace or for all. */
class AiConsentAnswersTest {
    private class Memory : ConsentStorage {
        var keys = emptySet<String>()

        override fun read() = keys

        override fun write(keys: Set<String>) {
            this.keys = keys
        }
    }

    private val storage = Memory()

    @Test
    fun anAnswerIsNoUntilGivenAndIsKeptPerWorkspaceAndServer() {
        val store = AiConsentStore("a.example", storage)
        assertFalse(store.isAllowed("ws_a"))
        store.setAllowed("ws_a", true)
        assertTrue(AiConsentStore("a.example", storage).isAllowed("ws_a"))
        assertFalse(store.isAllowed("ws_b"))
        assertFalse(AiConsentStore("b.example", storage).isAllowed("ws_a"))
    }

    @Test
    fun takingItBackAndSigningOutAreKept() {
        val store = AiConsentStore("a.example", storage)
        store.setAllowed("ws_a", true)
        store.setAllowed("ws_b", true)
        store.setAllowed("ws_a", false)
        assertFalse(AiConsentStore("a.example", storage).isAllowed("ws_a"))
        assertTrue(store.isAllowed("ws_b"))
        store.removeAll()
        assertTrue(storage.keys.isEmpty())
    }

    @Test
    fun aProcessorNotYetAgreedToIsAskedAbout() {
        val store = AiConsentStore("a.example", storage)
        store.setAllowed("ws_a", true)
        // A yes given while nobody was named says nothing about who is named later.
        store.note("ws_a", AiProcessor("Anthropic", emptyList()))
        assertFalse(store.isAllowed("ws_a"))
        store.setAllowed("ws_a", true)
        assertTrue(AiConsentStore("a.example", storage).apply { note("ws_a", AiProcessor("Anthropic", emptyList())) }.isAllowed("ws_a"))

        store.note("ws_a", AiProcessor("Anthropic", listOf("OpenAI")))
        assertFalse(store.isAllowed("ws_a"))
        store.setAllowed("ws_a", true)
        store.note("ws_a", AiProcessor("OpenAI", emptyList()))
        assertTrue("both were agreed to", store.isAllowed("ws_a"))

        store.note("ws_a", AiProcessor("OpenAI", emptyList(), otherProviders = true))
        assertFalse(store.isAllowed("ws_a"))
        store.setAllowed("ws_a", true)
        assertTrue(store.isAllowed("ws_a"))

        // An answer that names nobody takes nothing away, and taking the yes back forgets the names.
        store.note("ws_a", null)
        assertTrue(store.isAllowed("ws_a"))
        store.setAllowed("ws_a", false)
        assertTrue(storage.keys.isEmpty())
    }
}
