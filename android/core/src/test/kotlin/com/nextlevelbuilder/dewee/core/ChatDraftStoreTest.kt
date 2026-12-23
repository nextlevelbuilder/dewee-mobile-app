package com.nextlevelbuilder.dewee.core

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatDraftStoreTest {
    private val dir: File = Files.createTempDirectory("chat-drafts").toFile().apply { deleteOnExit() }
    private val file = File(dir, "Dewee/chat-drafts.json")

    @Test
    fun draftsArePerChatAndSurviveRelaunch() {
        val a = ChatDraftStore.key("ws", "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        val b = ChatDraftStore.key("ws", "agent:super-agent:app:direct:usr_synthetic_0001-b2")
        ChatDraftStore(file).apply {
            setDraft("Câu hỏi cho A", a)
            setDraft("Question for B", b)
        }
        val relaunched = ChatDraftStore(file)
        assertEquals("Câu hỏi cho A", relaunched.draft(a))
        assertEquals("Question for B", relaunched.draft(b))
        assertFalse(File(file.parentFile, "chat-drafts.json.tmp").exists())
    }

    @Test
    fun blankDraftIsRemoved() {
        val store = ChatDraftStore(file)
        store.setDraft("text", "k")
        store.setDraft("   \n", "k")
        assertEquals("", ChatDraftStore(file).draft("k"))
    }

    @Test
    fun moveAndRemoveAll() {
        val store = ChatDraftStore(file)
        val newSlot = ChatDraftStore.key("ws", ChatDraftStore.NEW_CHAT)
        store.setDraft("hello", newSlot)
        store.moveDraft(newSlot, ChatDraftStore.key("ws", "s1"))
        assertEquals("", store.draft(newSlot))
        assertEquals("hello", ChatDraftStore(file).draft(ChatDraftStore.key("ws", "s1")))

        store.setDraft("other", ChatDraftStore.key("ws2", "s2"))
        store.removeAll { true }
        val relaunched = ChatDraftStore(file)
        assertEquals("", relaunched.draft(ChatDraftStore.key("ws", "s1")))
        assertEquals("", relaunched.draft(ChatDraftStore.key("ws2", "s2")))
    }

    @Test
    fun sentTurnTakesTheDraftsPlaceUntilItEnds() {
        val slot = ChatDraftStore.key("ws", ChatDraftStore.NEW_CHAT)
        val turn = SentTurn("Xin chào", messagesBefore = 3)
        val store = ChatDraftStore(file)
        store.setDraft("Xin chào", slot)
        store.beginTurn(slot, turn, draft = "")
        assertEquals(turn, ChatDraftStore(file).sentTurn(slot))
        assertEquals("", ChatDraftStore(file).draft(slot))

        store.endTurn(slot, draft = "Xin chào")
        assertNull(ChatDraftStore(file).sentTurn(slot))
        assertEquals("Xin chào", ChatDraftStore(file).draft(slot))

        store.beginTurn(slot, turn, draft = "")
        store.removeAll { true }
        assertNull(ChatDraftStore(file).sentTurn(slot))
        assertFalse("nothing typed stays on disk", "Xin" in file.readText())
    }

    @Test
    fun unreadableFileStartsEmpty() {
        file.parentFile.mkdirs()
        file.writeText("not json")
        assertEquals("", ChatDraftStore(file).draft("k"))
    }

    @Test
    fun inMemoryStoreWritesNothing() {
        val store = ChatDraftStore(null)
        store.setDraft("text", "k")
        assertEquals("text", store.draft("k"))
        assertTrue(dir.listFiles().orEmpty().isEmpty())
    }
}
