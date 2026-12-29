package com.nextlevelbuilder.dewee.core

/** A message as the chat screen shows it. */
data class ChatMessage(
    val id: String,
    val role: Role,
    val content: String,
    val delivery: Delivery,
    /** Files the agent delivered with this reply. */
    val files: List<ChatFileRef> = emptyList(),
    /** Files the person sent with this message; they name a file and open nothing. */
    val attachments: List<ChatAttachment> = emptyList(),
) {
    enum class Role { USER, ASSISTANT }

    enum class Delivery {
        /** Stored on the Gateway (read back from history). */
        STORED,

        /** Sent from this device; not yet read back from history. */
        SENT,

        /** The reply is still arriving. */
        STREAMING,

        /** The reply was stopped before it finished. */
        STOPPED,

        /** Its outcome is unknown until history is read again. */
        NOT_CONFIRMED,

        /** The person's message certainly did not go out; it is here to be sent again. */
        NOT_SENT,
    }
}

/**
 * The messages of one chat: what history confirmed, followed by what this device sent or is
 * receiving. Pure logic so it is tested without a network.
 *
 * History is the source of truth. Reading it again ([applyHistory]) replaces every local message
 * that has settled, so a reply is never shown twice and nothing unconfirmed is presented as stored.
 */
class ChatTranscript {
    private val stored = mutableListOf<ChatMessage>()
    private val local = mutableListOf<ChatMessage>()
    private var localCounter = 0

    /** Where the next history read starts; null until the first page arrives. */
    var nextCursor: String? = null
        private set

    val messages: List<ChatMessage> get() = stored + local

    val isStreaming: Boolean get() = local.any { it.delivery == ChatMessage.Delivery.STREAMING }

    /**
     * Applies one history page. `reset` (or the first page) replaces what is stored; later pages
     * append, skipping ids already held. Settled local messages are dropped because history now
     * holds them; a message still streaming is kept, and a stopped partial reply stays until
     * history holds a stored reply in its place. Tool output is internal and never shown.
     *
     * @return whether the page held a user message, so a turn of unknown outcome can be told apart.
     */
    fun applyHistory(page: ChatHistoryPage): Boolean {
        val replaces = page.reset || nextCursor == null
        val incoming = page.messages.mapNotNull { message ->
            val role = when (message.role) {
                "user" -> ChatMessage.Role.USER
                "assistant" -> ChatMessage.Role.ASSISTANT
                else -> return@mapNotNull null
            }
            ChatMessage(
                id = message.id,
                role = role,
                content = ChatFiles.withoutFileTokens(message.content),
                delivery = ChatMessage.Delivery.STORED,
                files = message.deliveredFiles,
                attachments = message.attachedFiles,
            )
        }
        if (replaces) {
            stored.clear()
            stored += incoming
        } else {
            val known = stored.mapTo(HashSet()) { it.id }
            stored += incoming.filter { it.id !in known }
        }
        nextCursor = page.nextCursor
        // Nothing new is stored: what this device shows is still the only copy of it.
        if (incoming.isEmpty() && !replaces) return false
        val storedReply = incoming.any { it.role == ChatMessage.Role.ASSISTANT }
        local.removeAll {
            it.delivery != ChatMessage.Delivery.STREAMING && (it.delivery != ChatMessage.Delivery.STOPPED || storedReply)
        }
        return incoming.any { it.role == ChatMessage.Role.USER }
    }

    /** Adds the person's own message as sent and opens an empty streaming reply after it. Returns the message's id. */
    fun beginTurn(text: String, attachments: List<ChatAttachment> = emptyList()): String {
        val id = nextLocalId()
        local += ChatMessage(id, ChatMessage.Role.USER, text, ChatMessage.Delivery.SENT, attachments = attachments)
        local += ChatMessage(nextLocalId(), ChatMessage.Role.ASSISTANT, "", ChatMessage.Delivery.STREAMING)
        return id
    }

    /** Opens an empty streaming reply with no message of the person's before it. */
    fun beginReply() {
        local += ChatMessage(nextLocalId(), ChatMessage.Role.ASSISTANT, "", ChatMessage.Delivery.STREAMING)
    }

    /** Applies one stream event to the open reply. */
    fun apply(event: ChatStreamEvent) {
        val index = local.indexOfLast { it.delivery == ChatMessage.Delivery.STREAMING }
        if (index < 0) return
        val open = local[index]
        when (event) {
            is ChatStreamEvent.Delta -> local[index] = open.copy(content = open.content + event.text)
            is ChatStreamEvent.Completed -> local[index] = open.copy(
                content = ChatFiles.withoutFileTokens(event.content),
                delivery = ChatMessage.Delivery.SENT,
                files = event.media,
            )
            else -> Unit
        }
    }

    /**
     * Ends the open reply without an answer. A stopped reply keeps the text that arrived; a failed
     * one marks the whole turn as not confirmed. [confirmed] is false while the person's message may
     * not have reached the chat.
     */
    fun endTurn(stopped: Boolean, confirmed: Boolean = stopped) {
        val index = local.indexOfLast { it.delivery == ChatMessage.Delivery.STREAMING }
        if (index < 0) return
        val partial = local.removeAt(index)
        if (stopped) {
            if (partial.content.isNotEmpty()) local.add(index, partial.copy(delivery = ChatMessage.Delivery.STOPPED))
        } else if (partial.content.isNotEmpty()) {
            local += partial.copy(delivery = ChatMessage.Delivery.NOT_CONFIRMED)
        }
        if (confirmed) return
        val user = local.indexOfLast { it.role == ChatMessage.Role.USER }
        if (user >= 0) local[user] = local[user].copy(delivery = ChatMessage.Delivery.NOT_CONFIRMED)
    }

    /** The message [beginTurn] named [id] is known not to have gone out. Another unconfirmed one keeps its own doubt. */
    fun markNotSent(id: String) {
        val index = local.indexOfFirst { it.id == id && it.delivery == ChatMessage.Delivery.NOT_CONFIRMED }
        if (index >= 0) local[index] = local[index].copy(delivery = ChatMessage.Delivery.NOT_SENT)
    }

    /** Whether the message [beginTurn] named [id] is still shown as not confirmed or not sent. */
    fun showsUnconfirmed(id: String): Boolean = local.any { it.id == id && it.delivery in UNDELIVERED }

    /** Removes the undelivered message [id] and what arrived of its reply, and no other one. */
    fun dropUnconfirmedTurn(id: String) {
        val index = local.indexOfFirst { it.id == id && it.delivery in UNDELIVERED }
        if (index < 0) return
        local.removeAt(index)
        while (local.getOrNull(index)?.let { it.role == ChatMessage.Role.ASSISTANT && it.delivery == ChatMessage.Delivery.NOT_CONFIRMED } == true) {
            local.removeAt(index)
        }
    }

    private fun nextLocalId(): String {
        localCounter += 1
        return "local-$localCounter"
    }

    private companion object {
        val UNDELIVERED = setOf(ChatMessage.Delivery.NOT_CONFIRMED, ChatMessage.Delivery.NOT_SENT)
    }
}
