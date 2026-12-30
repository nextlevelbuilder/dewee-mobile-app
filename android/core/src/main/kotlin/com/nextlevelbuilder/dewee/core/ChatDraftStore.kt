package com.nextlevelbuilder.dewee.core

import java.io.File
import java.io.IOException
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/**
 * A message that left the composer and is not yet known to be in the chat's history.
 *
 * @param messagesBefore how many of the person's messages the chat held before it, so its history
 *   can tell whether this one was stored.
 * @param neverLeft true once it is certain that the chat does not hold it: the person has it back.
 * @param unnamed true while no session key is known for the chat it was sent to, so no history can
 *   tell whether it arrived.
 * @param settled true when it needs no decision any more and is only kept beside undecided ones, so
 *   that its own stored message is not taken for one of theirs.
 * @param id tells messages with the same words apart; empty only in a file of an older version.
 */
@Serializable
data class SentTurn(
    val text: String,
    val messagesBefore: Int,
    val neverLeft: Boolean = false,
    val unnamed: Boolean = false,
    val settled: Boolean = false,
    val id: String = "",
) {
    /** History can and still has to say whether it arrived. */
    val isUndecided: Boolean get() = !neverLeft && !unnamed && !settled
}

/**
 * Unsent chat drafts, one per chat, kept across relaunch and process death, and beside each the
 * messages sent from it ([SentTurn]) in order, so text that left the composer is not lost before the
 * Gateway is known to hold it or the person has it back. A new chat also keeps the agent chosen for
 * it, so its text never goes to another one after a relaunch.
 *
 * Stored as one small JSON file in the app's private no-backup directory, replaced atomically on
 * every change. Drafts are never sent anywhere by this store. A key holds the workspace and the
 * chat: a named chat's session key is the Gateway's and names its owner, but the local id of a chat
 * without one ([newChats]) names only the workspace, not the account. Drafts stay with one sign-in because [removeAll]
 * clears every draft when the sign-in ends, and a conversation that was shut down writes none
 * after that.
 *
 * @param file null keeps drafts in memory only.
 */
class ChatDraftStore(private val file: File?) {
    private val lock = Any()
    private val drafts: MutableMap<String, String> = load(file)

    /**
     * Messages an open conversation looks after. A chat opened from the list before the device that
     * started it learned its key has two conversations; one must not take the other's.
     */
    private val claimed = mutableSetOf<String>()

    fun draft(key: String): String = synchronized(lock) { drafts[key].orEmpty() }

    /** Saves (or, for blank text, removes) a draft and writes it through at once. */
    fun setDraft(text: String, key: String) = synchronized(lock) {
        if (put(key, text)) persist()
    }

    private fun put(key: String, text: String): Boolean =
        if (text.isBlank()) drafts.remove(key) != null else drafts.put(key, text) != text

    /** Every entry whose key starts with [prefix], by the rest of the key. */
    fun entries(prefix: String): Map<String, String> = synchronized(lock) {
        drafts.filterKeys { it.startsWith(prefix) }.mapKeys { it.key.removePrefix(prefix) }
    }

    /**
     * Forgets the other unfinished work (room drafts, agent changes) of workspaces that are not in
     * [workspaceIds] any more. Chat drafts keep their own rules.
     */
    fun removeSavedWork(workspaceIds: Set<String>) = synchronized(lock) {
        val gone = drafts.keys.filter { key ->
            val parts = key.split('\u001F')
            parts.size > 2 && parts[1] in SAVED_WORK && parts[0] !in workspaceIds
        }
        if (gone.isNotEmpty()) {
            drafts.keys.removeAll(gone.toSet())
            persist()
        }
    }

    /** The agent chosen for a new chat; null is the workspace's Super Agent, also in a file of an older version. */
    fun agent(key: String): String? = synchronized(lock) { drafts[agentSlot(key)]?.takeIf(AgentKeys::isValid) }

    /** Keeps who a new chat goes to beside its text, until [moveDraft] gives the chat its session key. */
    fun setAgent(agentKey: String?, key: String) = synchronized(lock) {
        val slot = agentSlot(key)
        val changed = if (agentKey == null) drafts.remove(slot) != null else drafts.put(slot, agentKey) != agentKey
        if (changed) persist()
    }

    /**
     * Moves a draft and the sent messages to a new key (a new chat that just received its session key)
     * in one write. What that key already holds stays, beside them. The chosen agent is dropped, as
     * the session key says who answers.
     */
    fun moveDraft(from: String, to: String) = synchronized(lock) {
        val turns = sentTurns(from)
        val text = drafts.remove(from)
        val hadAgent = drafts.remove(agentSlot(from)) != null
        if (text != null) drafts[to] = listOfNotNull(text, drafts[to].takeIf { it != text }).joinToString("\n\n")
        if (turns.isNotEmpty()) {
            drafts.remove(turnKey(from))
            putTurns(to, sentTurns(to) + turns)
        }
        if (text != null || hadAgent || turns.isNotEmpty()) persist()
    }

    /** The local ids of the workspace's chats without a session key that hold a draft, a sent message or a chosen agent. */
    fun newChats(workspaceId: String): List<String> = synchronized(lock) {
        val prefix = key(workspaceId, "")
        drafts.keys.filter { it.startsWith(prefix) }
            .map { it.removePrefix(prefix).removeSuffix(TURN_MARK).removeSuffix(AGENT_MARK) }
            .filter { it == EARLIER_NEW_CHAT || it.startsWith(NEW_CHAT_PREFIX) }
            .distinct()
    }

    /** The messages kept for the chat, in the order they were sent. */
    fun sentTurns(key: String): List<SentTurn> = synchronized(lock) {
        val saved = drafts[turnKey(key)] ?: return@synchronized emptyList()
        try {
            // An older version kept a single message here.
            if (saved.trimStart().startsWith("{")) {
                listOf(RelayJson.json.decodeFromString(SentTurn.serializer(), saved))
            } else {
                RelayJson.json.decodeFromString(TURNS, saved)
            }
        } catch (e: IllegalArgumentException) {
            emptyList()
        }
    }

    /** Hands the chat's messages that no open conversation looks after to the caller, until [releaseTurns]. */
    fun claimTurns(key: String): List<SentTurn> = synchronized(lock) {
        val all = sentTurns(key).map { if (it.id.isEmpty()) it.copy(id = UUID.randomUUID().toString()) else it }
        putTurns(key, all)
        all.filter { claimed.add(it.id) }
    }

    /** The conversation is over; the next one of the same chat looks after its messages. */
    fun releaseTurns(ids: Set<String>): Unit = synchronized(lock) { claimed.removeAll(ids) }

    /**
     * Saves [turns] in place of the caller's [own] messages and, in the same write, the composer text,
     * so neither is lost between the two. A null [draft] leaves the stored one alone.
     */
    fun saveTurns(key: String, own: Set<String>, turns: List<SentTurn>, draft: String?) = synchronized(lock) {
        claimed += turns.map { it.id }
        val changed = putTurns(key, sentTurns(key).filter { it.id !in own } + turns)
        if ((draft != null && put(key, draft)) || changed) persist()
    }

    private fun putTurns(key: String, turns: List<SentTurn>): Boolean {
        if (turns.isEmpty()) return drafts.remove(turnKey(key)) != null
        val saved = RelayJson.json.encodeToString(TURNS, turns)
        return drafts.put(turnKey(key), saved) != saved
    }

    /** Removes drafts, sent messages and chosen agents alike. With none left the file goes too, also one that could not be read. */
    fun removeAll(predicate: (String) -> Boolean) = synchronized(lock) {
        if (drafts.keys.removeAll(predicate) || drafts.isEmpty()) persist()
    }

    private fun persist() {
        val target = file ?: return
        val temporary = File(target.parentFile, "${target.name}.tmp")
        if (drafts.isEmpty()) {
            // Deleting needs no free space, so removed text is gone on a full device too.
            target.delete()
            temporary.delete()
            return
        }
        try {
            target.parentFile?.mkdirs()
            temporary.writeText(RelayJson.json.encodeToString(SERIALIZER, drafts.toMap()))
            try {
                Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            } catch (e: AtomicMoveNotSupportedException) {
                Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        } catch (e: IOException) {
            // A draft that cannot be written stays in memory for this run; nothing is lost from the
            // composer, and the next successful write stores it.
        }
    }

    companion object {
        /** Local ids of new chats start with this, so what they hold is found after a relaunch. */
        const val NEW_CHAT_PREFIX = "new-"

        /** The one slot all new chats of a workspace shared in older versions, still read as one chat. */
        const val EARLIER_NEW_CHAT = "new"

        /** Marks of the other unfinished work kept here, after the workspace id. */
        const val ROOM_DRAFT = "room-draft"
        const val AGENT_CHANGE = "agent-change"
        const val DOCUMENT_DRAFT = "document-draft"

        private val SAVED_WORK = setOf(ROOM_DRAFT, AGENT_CHANGE, DOCUMENT_DRAFT)

        private const val TURN_MARK = "\u001Fsent"
        private const val AGENT_MARK = "\u001Fagent"

        private val TURNS = ListSerializer(SentTurn.serializer())
        private val SERIALIZER = MapSerializer(String.serializer(), String.serializer())

        /** The key of a draft: the workspace and the chat (its session key, or its local id until it has one). */
        fun key(workspaceId: String, chat: String): String = "$workspaceId\u001F$chat"

        private fun turnKey(key: String): String = "$key$TURN_MARK"

        private fun agentSlot(key: String): String = "$key$AGENT_MARK"

        private fun load(file: File?): MutableMap<String, String> {
            if (file == null || !file.exists()) return mutableMapOf()
            return try {
                RelayJson.json.decodeFromString(SERIALIZER, file.readText()).toMutableMap()
            } catch (e: IOException) {
                mutableMapOf()
            } catch (e: SerializationException) {
                mutableMapOf()
            } catch (e: IllegalArgumentException) {
                mutableMapOf()
            }
        }
    }
}
