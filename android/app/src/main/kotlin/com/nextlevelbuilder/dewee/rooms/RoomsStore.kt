package com.nextlevelbuilder.dewee.rooms

import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.core.Agent
import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomAddMemberRequest
import com.nextlevelbuilder.dewee.core.RoomAgentRequest
import com.nextlevelbuilder.dewee.core.RoomCreateRequest
import com.nextlevelbuilder.dewee.core.RoomDefaultsRequest
import com.nextlevelbuilder.dewee.core.RoomDetails
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomDmRequest
import com.nextlevelbuilder.dewee.core.RoomHistory
import com.nextlevelbuilder.dewee.core.RoomIdRequest
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.core.RoomListRequest
import com.nextlevelbuilder.dewee.core.RoomMemberHistoryRequest
import com.nextlevelbuilder.dewee.core.RoomMemberRequest
import com.nextlevelbuilder.dewee.core.RoomRole
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RoomRelay
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The person's rooms with the names of the people in them. */
data class RoomsIndex(
    val rooms: List<Room>,
    val people: RoomDirectory,
    /** There are more rooms than were read. */
    val isTruncated: Boolean,
)

/** How a change to a room ended. */
sealed interface RoomWrite {
    data object Done : RoomWrite

    /** The server said no, so nothing changed. */
    data class Refused(val requestId: String?) : RoomWrite

    /** The room was changed by someone else since it was read. */
    data class Stale(val requestId: String?) : RoomWrite

    /** It may or may not have happened, so it is not sent again by itself. */
    data class Unknown(val requestId: String?) : RoomWrite
}

/** A new group or direct message: the id when it exists, and whether every invitation got through. */
data class RoomCreated(val result: RoomWrite, val roomId: String? = null, val invitedAll: Boolean = true)

/**
 * The rooms of the open workspace. Everything is held in memory and goes with the workspace;
 * no message is ever written to the device.
 */
class RoomsStore(
    private val session: WorkspaceSession,
    private val relay: RoomRelay,
    private val data: WorkspaceDataRelay,
    private val consent: AiConsentStore,
) {
    val index: LiveRead<RoomsIndex> = LiveRead(session) { readIndex() }
    val directory: LiveRead<RoomDirectory> = LiveRead(session) { relay.roomDirectory(session.workspaceId) }

    /** The agents that can be added to a room. */
    val agents: LiveRead<List<Agent>> = LiveRead(session, isEmpty = { it.isEmpty() }) { data.agents(session.workspaceId).agents }

    private val drafts = MutableStateFlow<Map<String, RoomDraft>>(emptyMap())

    /** What is being written, by room. */
    val writing: StateFlow<Map<String, RoomDraft>> = drafts.asStateFlow()

    private var current: RoomConversation? = null

    private val mutablePartial = MutableStateFlow<Set<String>>(emptySet())

    /** New rooms where some invitations were not confirmed. */
    val partlyInvited: StateFlow<Set<String>> = mutablePartial.asStateFlow()

    fun dismissPartial(roomId: String) {
        mutablePartial.value -= roomId
    }

    /** The open room. Another room, or [release], drops what was read of the one before. */
    fun conversation(roomId: String): RoomConversation =
        current?.takeIf { it.roomId == roomId } ?: RoomConversation(session, relay, roomId, drafts).also { current = it }

    fun release(conversation: RoomConversation) {
        if (current === conversation) current = null
    }

    val isAiAllowed: Boolean get() = consent.isAllowed(session.workspaceId)

    fun allowAi() = consent.setAllowed(session.workspaceId, true)

    private suspend fun readIndex(): RoomsIndex {
        val people = relay.roomDirectory(session.workspaceId)
        val rooms = LinkedHashMap<String, Room>()
        var cursor: String? = null
        var pages = 0
        do {
            val page = relay.rooms(session.workspaceId, RoomListRequest(cursor))
            if (page.selfUserId != people.selfUserId) throw RelayError.Malformed(null, null)
            page.rooms.filter { it.kind != RoomKind.UNKNOWN }.forEach { rooms.putIfAbsent(it.id, it) }
            cursor = page.nextCursor.takeIf { it != cursor }
        } while (cursor != null && ++pages < MAX_PAGES)
        return RoomsIndex(rooms.values.toList(), people, isTruncated = cursor != null)
    }

    suspend fun details(roomId: String): RoomDetails = relay.room(session.workspaceId, RoomIdRequest(roomId))

    /** The invitations go on even when the screen is left meanwhile. */
    suspend fun createGroup(name: String, people: List<String>, agentKeys: List<String>): RoomCreated =
        session.scope.async { create(name, people, agentKeys) }.await()

    private suspend fun create(name: String, people: List<String>, agentKeys: List<String>): RoomCreated {
        var id: String? = null
        val made = write {
            id = relay.createRoom(session.workspaceId, RoomCreateRequest(name.trim(), visibility = "private")).room.id
        }
        val roomId = id ?: return RoomCreated(made)
        val invited = invite(roomId, people, agentKeys, RoomRole.MEMBER)
        if (invited != RoomWrite.Done) mutablePartial.value += roomId
        return RoomCreated(made, roomId, invited == RoomWrite.Done)
    }

    suspend fun directMessage(userId: String): RoomCreated {
        var id: String? = null
        val made = write { id = relay.directMessage(session.workspaceId, RoomDmRequest(userId)).room.id }
        return RoomCreated(made, id)
    }

    /** One at a time, so a failure leaves a list the person can check. */
    suspend fun invite(roomId: String, people: List<String>, agentKeys: List<String>, role: RoomRole): RoomWrite = write {
        people.forEach { if (session.isOpen) relay.addRoomMember(session.workspaceId, RoomAddMemberRequest(roomId, it, role)) }
        agentKeys.forEach { if (session.isOpen) relay.addRoomAgent(session.workspaceId, RoomAgentRequest(roomId, it)) }
    }

    suspend fun removeMember(roomId: String, userId: String): RoomWrite =
        write { relay.removeRoomMember(session.workspaceId, RoomMemberRequest(roomId, userId)) }

    suspend fun removeAgent(roomId: String, agentKey: String): RoomWrite =
        write { relay.removeRoomAgent(session.workspaceId, RoomAgentRequest(roomId, agentKey)) }

    suspend fun setMemberHistory(roomId: String, userId: String, history: RoomHistory): RoomWrite =
        write { relay.roomMemberHistory(session.workspaceId, RoomMemberHistoryRequest(roomId, userId, history)) }

    suspend fun setDefaults(room: Room, newMembers: RoomHistory, returning: RoomHistory): RoomWrite = write {
        relay.roomDefaults(session.workspaceId, RoomDefaultsRequest(room.id, newMembers, returning, room.version))
    }

    private suspend fun write(block: suspend () -> Unit): RoomWrite = try {
        session.confirmed { block() }
        RoomWrite.Done
    } catch (e: RelayError) {
        when {
            e is RelayError.Server && e.code == "version_conflict" -> RoomWrite.Stale(e.requestId)
            e is RelayError.Server && e.status < 500 -> RoomWrite.Refused(e.requestId)
            e is RelayError.Network && !e.mayHaveReachedServer -> RoomWrite.Refused(e.requestId)
            e is RelayError.SignedOut -> RoomWrite.Refused(null)
            else -> RoomWrite.Unknown(e.requestId)
        }
    }

    private companion object {
        const val MAX_PAGES = 5
    }
}
