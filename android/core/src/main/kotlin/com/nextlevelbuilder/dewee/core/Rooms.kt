package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/*
 * Rooms and direct messages: `POST /workspaces/{id}/rooms/{op}`, after `collab-v0.schema.json`.
 * Request bodies are closed, so each class holds exactly the fields its operation takes and a field
 * that is null is left out.
 */

/** How much of the earlier conversation a person who joins may read. */
@Serializable(with = RoomHistorySerializer::class)
enum class RoomHistory(override val wire: String) : WireValue {
    NONE("none"),
    LAST_20("last_20"),
    LAST_100("last_100"),
    LAST_500("last_500"),
    ALL("all"),
    UNKNOWN(""),
}

object RoomHistorySerializer : OpenEnumSerializer<RoomHistory>("RoomHistory", RoomHistory.entries, RoomHistory.UNKNOWN)

/** A role this build does not know manages nothing and may not send. */
@Serializable(with = RoomRoleSerializer::class)
enum class RoomRole(override val wire: String) : WireValue {
    OWNER("owner"),
    ADMIN("admin"),
    MEMBER("member"),
    VIEWER("viewer"),
    SUGGEST("suggest"),
    UNKNOWN(""),
}

object RoomRoleSerializer : OpenEnumSerializer<RoomRole>("RoomRole", RoomRole.entries, RoomRole.UNKNOWN)

@Serializable(with = RoomKindSerializer::class)
enum class RoomKind(override val wire: String) : WireValue {
    ROOM("room"),
    DM("dm"),
    UNKNOWN(""),
}

object RoomKindSerializer : OpenEnumSerializer<RoomKind>("RoomKind", RoomKind.entries, RoomKind.UNKNOWN)

@Serializable
data class Room(
    val id: String,
    val name: String,
    val topic: String,
    val visibility: String,
    @Serializable(with = RoomKindSerializer::class) val kind: RoomKind,
    val status: String,
    val role: RoomRole,
    @SerialName("dm_peer_user_id") val dmPeerUserId: String? = null,
    @SerialName("last_public_seq") val lastPublicSeq: Long,
    @SerialName("last_read_public_seq") val lastReadPublicSeq: Long,
    @SerialName("policy_epoch") val policyEpoch: Long,
    val version: Long,
    @SerialName("new_member_history") val newMemberHistory: RoomHistory,
    @SerialName("returning_member_history") val returningMemberHistory: RoomHistory,
    @SerialName("updated_at") val updatedAt: String,
) {
    val isActive: Boolean get() = status == "active"
    val canSend: Boolean get() = isActive && role in setOf(RoomRole.OWNER, RoomRole.ADMIN, RoomRole.MEMBER)
    val canManage: Boolean get() = isActive && kind == RoomKind.ROOM && (role == RoomRole.OWNER || role == RoomRole.ADMIN)
    val unread: Long get() = (lastPublicSeq - lastReadPublicSeq).coerceAtLeast(0)
}

@Serializable
data class RoomMember(
    @SerialName("user_id") val userId: String,
    val role: RoomRole,
    @SerialName("joined_at") val joinedAt: String,
)

/** An agent of one room. [key] is the handle it is addressed by, as `@key`. */
@Serializable
data class RoomAgent(
    @SerialName("agent_key") val key: String,
    val name: String,
)

/** Strict, as in the contract: a sender this build does not know is not shown as anyone. */
@Serializable
enum class RoomSender {
    @SerialName("human") HUMAN,
    @SerialName("agent") AGENT,
    @SerialName("system") SYSTEM,
}

/** Strict, so a private message can never be read as a public one. */
@Serializable
enum class RoomVisibility {
    @SerialName("public") PUBLIC,
    @SerialName("addressed_private") PRIVATE,
    @SerialName("system") SYSTEM,
}

@Serializable
data class RoomMessage(
    val id: String,
    @SerialName("room_id") val roomId: String,
    @SerialName("sender_kind") val sender: RoomSender,
    @SerialName("sender_user_id") val senderUserId: String? = null,
    @SerialName("sender_agent_key") val senderAgentKey: String? = null,
    @SerialName("client_message_id") val clientMessageId: String? = null,
    val visibility: RoomVisibility,
    /** Empty only for a message that was removed. */
    @SerialName("body_md") val body: String,
    @SerialName("public_seq") val publicSeq: Long? = null,
    @SerialName("anchor_public_seq") val anchorPublicSeq: Long,
    @SerialName("reply_to_message_id") val replyToId: String? = null,
    @SerialName("thread_root_id") val threadRootId: String? = null,
    @SerialName("created_at") val createdAt: String,
    @SerialName("task_id") val taskId: String? = null,
    @SerialName("trace_id") val traceId: String? = null,
    @SerialName("approval_id") val approvalId: String? = null,
    val phase: String? = null,
) {
    val isRemoved: Boolean get() = body.isEmpty()
    val isPrivate: Boolean get() = visibility == RoomVisibility.PRIVATE

    /** The words as they may be kept and shown: a signed file link never is. */
    fun withoutFileTokens(): RoomMessage = copy(body = ChatFiles.withoutFileTokens(body))
}

@Serializable
data class RoomEvent(
    val type: String,
    @SerialName("event_id") val eventId: String,
    val message: RoomMessage? = null,
)

@Serializable
data class RoomPerson(
    @SerialName("user_id") val userId: String,
    val name: String,
)

@Serializable
data class RoomDirectory(
    val users: List<RoomPerson>,
    @SerialName("self_user_id") val selfUserId: String,
    val truncated: Boolean = false,
) {
    fun nameOf(userId: String?): String? = users.firstOrNull { it.userId == userId }?.name
}

@Serializable
data class RoomList(
    val rooms: List<Room>,
    @SerialName("next_cursor") val nextCursor: String? = null,
    @SerialName("self_user_id") val selfUserId: String,
)

@Serializable
data class RoomEnvelope(val room: Room)

@Serializable
data class RoomDetails(
    val room: Room,
    val members: List<RoomMember>,
    val agents: List<RoomAgent>,
)

@Serializable
data class RoomAccepted(val ok: Boolean) {
    init {
        require(ok) { "ok is not true" }
    }
}

/** Newest first; [nextCursor] reads older ones, [snapshotCursor] is where syncing starts. */
@Serializable
data class RoomMessagePage(
    val messages: List<RoomMessage>,
    @SerialName("next_cursor") val nextCursor: String? = null,
    @SerialName("snapshot_cursor") val snapshotCursor: String,
    @SerialName("policy_epoch") val policyEpoch: Long,
    @SerialName("last_public_seq") val lastPublicSeq: Long,
)

@Serializable
data class RoomSendResult(val message: RoomMessage, val replayed: Boolean)

@Serializable
data class RoomSyncPage(
    val events: List<RoomEvent>,
    @SerialName("next_cursor") val nextCursor: String,
    @SerialName("has_more") val hasMore: Boolean,
    @SerialName("policy_epoch") val policyEpoch: Long,
)

@Serializable
data class RoomListRequest(val cursor: String? = null, val limit: Int? = null)

@Serializable
data class RoomCreateRequest(val name: String, val topic: String? = null, val visibility: String? = null)

@Serializable
data class RoomDmRequest(@SerialName("user_id") val userId: String)

@Serializable
data class RoomIdRequest(@SerialName("room_id") val roomId: String)

@Serializable
data class RoomAddMemberRequest(
    @SerialName("room_id") val roomId: String,
    @SerialName("user_id") val userId: String,
    val role: RoomRole? = null,
    val history: RoomHistory? = null,
)

@Serializable
data class RoomMemberRequest(@SerialName("room_id") val roomId: String, @SerialName("user_id") val userId: String)

@Serializable
data class RoomMemberHistoryRequest(
    @SerialName("room_id") val roomId: String,
    @SerialName("user_id") val userId: String,
    val history: RoomHistory,
)

@Serializable
data class RoomDefaultsRequest(
    @SerialName("room_id") val roomId: String,
    @SerialName("new_member_history") val newMemberHistory: RoomHistory,
    @SerialName("returning_member_history") val returningMemberHistory: RoomHistory,
    @SerialName("expected_version") val expectedVersion: Long,
)

@Serializable
data class RoomAgentRequest(@SerialName("room_id") val roomId: String, @SerialName("agent_key") val agentKey: String)

@Serializable
data class RoomPageRequest(@SerialName("room_id") val roomId: String, val cursor: String? = null, val limit: Int? = null)

/** One send, frozen: a retry is the same object, so the server can tell it is the same message. */
@Serializable
data class RoomSendRequest(
    @SerialName("room_id") val roomId: String,
    @SerialName("body_md") val body: String,
    @SerialName("client_message_id") val clientMessageId: String,
    val visibility: RoomVisibility? = null,
    @SerialName("recipient_user_ids") val recipientUserIds: List<String>? = null,
    @SerialName("reply_to_message_id") val replyToId: String? = null,
) {
    init {
        require(body.isNotBlank() && body.length <= MAX_BODY) { "body_md is out of range" }
        require(visibility != RoomVisibility.SYSTEM) { "visibility is not one a person sends" }
        val recipients = recipientUserIds?.size ?: 0
        require(if (visibility == RoomVisibility.PRIVATE) recipients in 1..MAX_RECIPIENTS else recipients == 0) {
            "recipient_user_ids do not match visibility"
        }
    }

    companion object {
        const val MAX_BODY = 32_768
        const val MAX_RECIPIENTS = 100
    }
}

@Serializable
data class RoomReadRequest(@SerialName("room_id") val roomId: String, @SerialName("public_seq") val publicSeq: Long) {
    init {
        require(publicSeq >= 0) { "public_seq is negative" }
    }
}

@Serializable
data class RoomAcceptRequest(@SerialName("room_id") val roomId: String, @SerialName("task_id") val taskId: String)

/** `POST /rooms/update`: an owner or admin renames a room. At least one of name, topic and visibility is sent. */
@Serializable
data class RoomUpdateRequest(
    @SerialName("room_id") val roomId: String,
    @SerialName("expected_version") val expectedVersion: Long,
    val name: String? = null,
    val topic: String? = null,
    val visibility: String? = null,
) {
    init {
        require(expectedVersion >= 1) { "expected_version is out of range" }
        require(name != null || topic != null || visibility != null) { "nothing to change" }
    }
}
