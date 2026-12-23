package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.chat.ConsentStorage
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
}
