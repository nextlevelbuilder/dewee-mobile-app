package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

private const val HISTORY_CURSOR_MAX = 512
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
 * strings, sent back exactly as they came; `reset` means drop what is held. `role` is closed: an unknown role fails (never shown).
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
        require(cursor.length in 1..HISTORY_CURSOR_MAX) { "cursor is empty or too long" }
        require(nextCursor.length in 1..HISTORY_CURSOR_MAX) { "next_cursor is empty or too long" }
    }
}

@Serializable
data class ChatHistoryMessage(
    val id: String,
    val role: String,
    val content: String,
    @SerialName("created_at") val createdAt: String,
    @SerialName("media_refs")
    @Serializable(with = ChatFileRefsSerializer::class)
    val mediaRefs: List<ChatFileRef> = emptyList(),
    @Serializable(with = ChatAttachmentsSerializer::class)
    val attachments: List<ChatAttachment> = emptyList(),
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
        require(role in HISTORY_ROLES) { "role '$role' is not known" }
    }

    /** Files an agent delivered with this message. A person's own files are only named, never opened. */
    val deliveredFiles: List<ChatFileRef>
        get() = if (role == "user") emptyList() else mediaRefs.take(ChatFiles.MAX_FILES_PER_MESSAGE)

    /** Files the person attached to this message. */
    val attachedFiles: List<ChatAttachment>
        get() = when {
            role != "user" -> emptyList()
            attachments.isNotEmpty() -> attachments.take(ChatFiles.MAX_FILES_PER_MESSAGE)
            else -> mediaRefs.take(ChatFiles.MAX_FILES_PER_MESSAGE).map { ChatAttachment(it.mimeType, it.kind, it.filename, it.size) }
        }
}

/** `POST /workspaces/{id}/chat/abort`. `aborted` false: nothing was running any more. */
@Serializable
data class ChatAbortResult(
    val aborted: Boolean,
)

/** `GET /workspaces/{id}/sessions/{key}/status`: whether the server still runs a turn of the chat. */
@Serializable
data class ChatSessionStatus(
    val running: Boolean,
    @SerialName("run_id") val runId: String?,
)
