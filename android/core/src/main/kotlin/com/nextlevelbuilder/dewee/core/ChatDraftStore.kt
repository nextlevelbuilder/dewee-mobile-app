package com.nextlevelbuilder.dewee.core

import java.io.File
import java.io.IOException
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/**
 * A message that went from the composer to the relay and whose outcome is not known yet.
 *
 * @param messagesBefore how many of the person's messages the chat held before it, so its history
 *   can tell whether this one was stored.
 * @param neverLeft true once it is certain that it did not reach the relay.
 */
@Serializable
data class SentTurn(val text: String, val messagesBefore: Int, val neverLeft: Boolean = false)

/**
 * Unsent chat drafts, one per chat, kept across relaunch and process death, and beside each the
 * message being sent ([SentTurn]), so text that left the composer is not lost before the Gateway
 * is known to hold it.
 *
 * Stored as one small JSON file in the app's private no-backup directory, replaced atomically on
 * every change. Drafts are never sent anywhere by this store. A key holds the workspace and the
 * chat: a named chat's session key is the Gateway's and names its owner, but the [NEW_CHAT] key
 * holds only the workspace, not the account. Drafts stay with one sign-in because [removeAll]
 * clears every draft when the sign-in ends, and a conversation that was shut down writes none
 * after that.
 *
 * @param file null keeps drafts in memory only.
 */
class ChatDraftStore(private val file: File?) {
    private val lock = Any()
    private val drafts: MutableMap<String, String> = load(file)

    fun draft(key: String): String = synchronized(lock) { drafts[key].orEmpty() }

    /** Saves (or, for blank text, removes) a draft and writes it through at once. */
    fun setDraft(text: String, key: String) = synchronized(lock) {
        if (put(key, text)) persist()
    }

    private fun put(key: String, text: String): Boolean =
        if (text.isBlank()) drafts.remove(key) != null else drafts.put(key, text) != text

    /** Moves a draft to a new key (a new chat that just received its session key). */
    fun moveDraft(from: String, to: String) = synchronized(lock) {
        val text = drafts.remove(from) ?: return@synchronized
        drafts[to] = text
        persist()
    }

    /** The chat's message of unknown outcome, if one was sent and never settled. */
    fun sentTurn(key: String): SentTurn? = synchronized(lock) {
        val saved = drafts[turnKey(key)] ?: return@synchronized null
        try {
            RelayJson.json.decodeFromString(SentTurn.serializer(), saved)
        } catch (e: IllegalArgumentException) {
            null
        }
    }

    /** Saves [turn] and what is left in the composer in one write, so neither is lost between the two. */
    fun beginTurn(key: String, turn: SentTurn, draft: String) = synchronized(lock) {
        drafts[turnKey(key)] = RelayJson.json.encodeToString(SentTurn.serializer(), turn)
        put(key, draft)
        persist()
    }

    /** Forgets the sent message; [draft] is the composer text from then on. */
    fun endTurn(key: String, draft: String) = synchronized(lock) {
        val ended = drafts.remove(turnKey(key)) != null
        if (put(key, draft) || ended) persist()
    }

    /** Removes drafts and sent messages alike. */
    fun removeAll(predicate: (String) -> Boolean) = synchronized(lock) {
        if (drafts.keys.removeAll(predicate)) persist()
    }

    private fun persist() {
        val target = file ?: return
        try {
            target.parentFile?.mkdirs()
            val temporary = File(target.parentFile, "${target.name}.tmp")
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
        /** The draft slot of the one unsent new chat per workspace, so it survives relaunch too. */
        const val NEW_CHAT = "new"

        private val SERIALIZER = MapSerializer(String.serializer(), String.serializer())

        /** The key of a draft: the workspace and the chat (its session key, or [NEW_CHAT]). */
        fun key(workspaceId: String, chat: String): String = "$workspaceId\u001F$chat"

        private fun turnKey(key: String): String = "$key\u001Fsent"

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
