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
        val newSlot = ChatDraftStore.key("ws", "new-1")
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
    fun movingKeepsWhatTheNewKeyHoldsAndTakesTheSentMessagesAlong() {
        val from = ChatDraftStore.key("ws", "new-1")
        val to = ChatDraftStore.key("ws", "s1")
        ChatDraftStore(file).apply {
            saveTurns(from, emptySet(), listOf(SentTurn("Sent", 0, id = "a")), draft = "Moved")
            saveTurns(to, emptySet(), listOf(SentTurn("Earlier", 0, id = "b")), draft = "There")
            moveDraft(from, to)
        }
        val relaunched = ChatDraftStore(file)
        assertEquals("Moved\n\nThere", relaunched.draft(to))
        assertEquals(listOf("b", "a"), relaunched.sentTurns(to).map { it.id })
        assertTrue(relaunched.newChats("ws").isEmpty())
    }

    @Test
    fun newChatsAreListedOnceForTheirOwnWorkspace() {
        val store = ChatDraftStore(file)
        store.saveTurns(ChatDraftStore.key("ws", "new-1"), emptySet(), listOf(SentTurn("Sent", 0, id = "a")), draft = "Typed")
        store.saveTurns(ChatDraftStore.key("ws", "new-2"), emptySet(), listOf(SentTurn("Sent", 0, id = "b")), draft = "")
        store.setDraft("Earlier version", ChatDraftStore.key("ws", ChatDraftStore.EARLIER_NEW_CHAT))
        store.setDraft("Named", ChatDraftStore.key("ws", "agent:writer:app:direct:usr_synthetic_0001-k1"))
        store.setDraft("Elsewhere", ChatDraftStore.key("ws2", "new-3"))
        assertEquals(setOf("new-1", "new-2", "new"), store.newChats("ws").toSet())
        assertEquals(3, ChatDraftStore(file).newChats("ws").size)
    }

    @Test
    fun sentTurnTakesTheDraftsPlaceUntilItEnds() {
        val slot = ChatDraftStore.key("ws", "new-1")
        val turn = SentTurn("Xin chào", messagesBefore = 3, id = "a")
        val store = ChatDraftStore(file)
        store.setDraft("Xin chào", slot)
        store.saveTurns(slot, setOf("a"), listOf(turn), draft = "")
        assertEquals(listOf(turn), ChatDraftStore(file).sentTurns(slot))
        assertEquals("", ChatDraftStore(file).draft(slot))

        store.saveTurns(slot, setOf("a"), emptyList(), draft = "Xin chào")
        assertTrue(ChatDraftStore(file).sentTurns(slot).isEmpty())
        assertEquals("Xin chào", ChatDraftStore(file).draft(slot))
    }

    @Test
    fun severalSentTurnsKeepTheirOrderAndSignOutRemovesAll() {
        val slot = ChatDraftStore.key("ws", "s1")
        val store = ChatDraftStore(file)
        val turns = listOf(SentTurn("Same", 1, id = "a"), SentTurn("Same", 1, neverLeft = true, id = "b"), SentTurn("Xin", 2, id = "c"))
        store.saveTurns(slot, emptySet(), turns, draft = "Next")
        assertEquals(turns, ChatDraftStore(file).sentTurns(slot))

        store.saveTurns(slot, setOf("a", "b", "c"), turns - turns[1], draft = null)
        assertEquals(listOf("a", "c"), ChatDraftStore(file).sentTurns(slot).map { it.id })
        assertEquals("a draft that was not named stays", "Next", ChatDraftStore(file).draft(slot))

        store.removeAll { true }
        assertTrue(ChatDraftStore(file).sentTurns(slot).isEmpty())
        assertFalse("nothing typed stays on disk", file.exists())
    }

    @Test
    fun fileOfAnOlderVersionWithOneSentTurnStillLoads() {
        file.parentFile.mkdirs()
        file.writeText("""{"ws\u001Fs1":"Next","ws\u001Fs1\u001Fsent":"{\"text\":\"Xin chào\",\"messagesBefore\":3}"}""")
        val store = ChatDraftStore(file)
        val key = ChatDraftStore.key("ws", "s1")
        val turn = store.claimTurns(key).single()
        assertEquals("Xin chào" to 3, turn.text to turn.messagesBefore)
        assertTrue("it can be told apart from now on", turn.id.isNotEmpty())
        assertEquals("Next", store.draft(key))
        store.saveTurns(key, setOf(turn.id), emptyList(), draft = null)
        assertTrue(ChatDraftStore(file).sentTurns(key).isEmpty())
    }

    @Test
    fun chosenAgentIsKeptWithItsChatUntilTheChatIsNamed() {
        val first = ChatDraftStore.key("ws", "new-1")
        val second = ChatDraftStore.key("ws", "new-2")
        val named = ChatDraftStore.key("ws", "s1")
        ChatDraftStore(file).apply {
            setAgent("writer", first)
            setDraft("Typed", first)
            setAgent("research", second)
        }
        val relaunched = ChatDraftStore(file)
        assertEquals("writer", relaunched.agent(first))
        assertEquals("research", relaunched.agent(second))
        assertEquals("the agent is no text of the chat", "", relaunched.draft(second))
        assertEquals("each chat is listed once", listOf("new-1", "new-2"), relaunched.newChats("ws").sorted())

        relaunched.moveDraft(first, named)
        relaunched.setAgent(null, second)
        val again = ChatDraftStore(file)
        assertEquals("Typed", again.draft(named))
        assertEquals("a named chat's key says who answers", listOf(null, null, null), listOf(first, second, named).map(again::agent))
        assertTrue(again.newChats("ws").isEmpty())
    }

    @Test
    fun agentNoChatCouldNameIsReadAsNoneAndSignOutRemovesIt() {
        file.parentFile.mkdirs()
        file.writeText("""{"ws\u001Fnew-1":"Typed","ws\u001Fnew-1\u001Fagent":"not a key!","ws\u001Fnew-2":"Older"}""")
        val store = ChatDraftStore(file)
        val first = ChatDraftStore.key("ws", "new-1")
        assertNull(store.agent(first))
        assertEquals("Typed", store.draft(first))
        assertNull(store.agent(ChatDraftStore.key("ws", "new-2")))

        store.setAgent("writer", first)
        store.removeAll { true }
        assertNull(store.agent(first))
        assertFalse(file.exists())
    }

    @Test
    fun turnsOfAnOpenConversationAreNotHandedToAnotherOne() {
        val slot = ChatDraftStore.key("ws", "new-1")
        val store = ChatDraftStore(file)
        store.saveTurns(slot, setOf("a"), listOf(SentTurn("First", 0, id = "a")), draft = "")
        assertTrue(store.claimTurns(slot).isEmpty())
        store.saveTurns(slot, setOf("b"), listOf(SentTurn("Second", 0, id = "b")), draft = "")
        assertEquals(listOf("a", "b"), store.sentTurns(slot).map { it.id })
        store.releaseTurns(setOf("a"))
        assertEquals(listOf("a"), store.claimTurns(slot).map { it.id })
    }

    @Test
    fun unreadableFileStartsEmpty() {
        file.parentFile.mkdirs()
        file.writeText("not json")
        assertEquals("", ChatDraftStore(file).draft("k"))
    }

    @Test
    fun removingAllLeavesNoFileBehindNotEvenAnUnreadableOne() {
        file.parentFile.mkdirs()
        val unfinished = File(file.parentFile, "chat-drafts.json.tmp")
        file.writeText("""{"ws\u001Fs1":"Private wor""")
        unfinished.writeText("Private")
        ChatDraftStore(file).removeAll { true }
        assertFalse(file.exists())
        assertFalse(unfinished.exists())
    }

    @Test
    fun inMemoryStoreWritesNothing() {
        val store = ChatDraftStore(null)
        store.setDraft("text", "k")
        assertEquals("text", store.draft("k"))
        assertTrue(dir.listFiles().orEmpty().isEmpty())
    }
}
