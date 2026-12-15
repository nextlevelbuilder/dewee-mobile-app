package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

private val HISTORY_CURSOR = Regex("^[0-9]{1,9}$")
private val HISTORY_ROLES = setOf("user", "assistant", "tool")

/** `GET /workspaces/{id}/sessions`: the member's own app chats. `key` is opaque; `title` may be empty. */
@Serializable
data class ChatSessionList(
    val sessions: List<ChatSessionSummary>,
    val total: Int,
    val limit: Int,
    val offset: Int,
)

@Serializable
data class ChatSessionSummary(
    val key: String,
    @SerialName("agent_key") val agentKey: String,
    val title: String,
    @SerialName("updated_at") val updatedAt: String,
    @SerialName("message_count") val messageCount: Int,
) {
    init {
        require(key.isNotEmpty()) { "key is empty" }
    }
}

/**
 * `POST /workspaces/{id}/chat/history`: one page read forward from `cursor`. Cursors are opaque
 * decimal strings; `reset` means drop what is held. `role` is closed: an unknown role fails (never shown).
 */
@Serializable
data class ChatHistoryPage(
    @SerialName("session_key") val sessionKey: String,
    val cursor: String,
    @SerialName("next_cursor") val nextCursor: String,
    val reset: Boolean,
    val messages: List<ChatHistoryMessage>,
) {
    init {
        require(HISTORY_CURSOR.matches(cursor)) { "cursor is not a decimal string" }
        require(HISTORY_CURSOR.matches(nextCursor)) { "next_cursor is not a decimal string" }
    }
}

@Serializable
data class ChatHistoryMessage(
    val id: String,
    val role: String,
    val content: String,
    @SerialName("created_at") val createdAt: String,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
        require(role in HISTORY_ROLES) { "role '$role' is not known" }
    }
}

/** `POST /workspaces/{id}/chat/abort`. `aborted` false: nothing was running any more. */
@Serializable
data class ChatAbortResult(
    val aborted: Boolean,
)
