package com.nextlevelbuilder.dewee.rooms

import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.core.Agent
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.RelayJson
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
import com.nextlevelbuilder.dewee.core.RoomSendRequest
import com.nextlevelbuilder.dewee.core.RoomUpdateRequest
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RoomRelay
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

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

/** A group or direct message being made, or how making it ended. */
data class RoomCreation(
    val isSending: Boolean = true,
    val made: RoomCreated? = null,
    /** The person left the screen, so the outcome is not for them to act on. */
    val isLeft: Boolean = false,
)

/** What is kept of a room draft across a restart: the person's own unsent words, never room history. */
@Serializable
private data class SavedRoomDraft(
    val text: String = "",
    val isPrivate: Boolean = false,
    val recipients: Set<String> = emptySet(),
    val replyToId: String? = null,
    val uncertain: RoomSendRequest? = null,
    val isConflict: Boolean = false,
)

/**
 * The rooms of the open workspace. What is read of them is held in memory and goes with the
 * workspace. Only drafts and undecided sends are written to [saved], in the app's private storage;
 * the sign-in's end removes them.
 */
class RoomsStore(
    private val session: WorkspaceSession,
    private val relay: RoomRelay,
    private val data: WorkspaceDataRelay,
    private val consent: AiConsentStore,
    private val saved: ChatDraftStore? = null,
) {
    private val prefix = ChatDraftStore.key(session.workspaceId, "${ChatDraftStore.ROOM_DRAFT}\u001F")

    val index: LiveRead<RoomsIndex> = LiveRead(session) { readIndex() }
    val directory: LiveRead<RoomDirectory> = LiveRead(session) { relay.roomDirectory(session.workspaceId) }

    /** The agents that can be added to a room. */
    val agents: LiveRead<List<Agent>> = LiveRead(session, isEmpty = { it.isEmpty() }) { data.agents(session.workspaceId).agents }

    private val drafts = MutableStateFlow(restore())

    /** What is being written, by room. */
    val writing: StateFlow<Map<String, RoomDraft>> = drafts.asStateFlow()

    private var current: RoomConversation? = null

    private val mutableCreations = MutableStateFlow<Map<Boolean, RoomCreation>>(emptyMap())

    /** The creation under way or just ended, by whether it is a direct message. */
    val creations: StateFlow<Map<Boolean, RoomCreation>> = mutableCreations.asStateFlow()

    private val mutablePartial = MutableStateFlow<Set<String>>(emptySet())

    /** New rooms where some invitations were not confirmed. */
    val partlyInvited: StateFlow<Set<String>> = mutablePartial.asStateFlow()

    fun dismissPartial(roomId: String) {
        mutablePartial.value -= roomId
    }

    /** The open room. Another room, or [release], drops what was read of the one before. */
    fun conversation(roomId: String): RoomConversation =
        current?.takeIf { it.roomId == roomId } ?: RoomConversation(session, relay, roomId, drafts, onDraft = ::save).also { current = it }

    fun release(conversation: RoomConversation) {
        if (current === conversation) current = null
    }

    val isAiAllowed: Boolean get() = consent.isAllowed(session.workspaceId)

    fun allowAi() = consent.setAllowed(session.workspaceId, true)

    /** Writes through every change. A closed workspace writes no more, so nothing returns after sign-out. */
    private fun save(roomId: String, draft: RoomDraft?) {
        if (!session.isOpen) return
        val text = draft?.let {
            val undecided = it.uncertain ?: it.inFlight.takeIf { _ -> it.isSending }
            if (it.text.isBlank() && undecided == null) return@let null
            val entry = SavedRoomDraft(it.text, it.isPrivate, it.recipients, it.replyToId, undecided, it.isConflict)
            RelayJson.json.encodeToString(SavedRoomDraft.serializer(), entry)
        }
        saved?.setDraft(text.orEmpty(), prefix + roomId)
    }

    private fun restore(): Map<String, RoomDraft> = saved?.entries(prefix).orEmpty().mapNotNull { (roomId, text) ->
        try {
            val it = RelayJson.json.decodeFromString(SavedRoomDraft.serializer(), text)
            roomId to RoomDraft(
                it.text, it.isPrivate, it.recipients, it.replyToId,
                uncertain = it.uncertain, isConflict = it.isConflict,
            )
        } catch (e: IllegalArgumentException) {
            null
        }
    }.toMap()

    private suspend fun readIndex(): RoomsIndex {
        // Only drafts older than this read can be judged by it.
        val drafted = drafts.value.keys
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
        // A room that is not listed any more is one the person lost.
        if (cursor == null) {
            (drafted - rooms.keys).forEach { lost ->
                drafts.value -= lost
                save(lost, null)
            }
        }
        return RoomsIndex(rooms.values.toList(), people, isTruncated = cursor != null)
    }

    suspend fun details(roomId: String): RoomDetails = relay.room(session.workspaceId, RoomIdRequest(roomId))

    /**
     * Makes a group, or a direct message with the one person in [people]. It runs for the workspace,
     * not the screen, so a recreated screen sees it under way and cannot make a second one.
     */
    fun startCreate(isDirect: Boolean, name: String, people: List<String>, agentKeys: List<String>) {
        val before = mutableCreations.value[isDirect]
        if (before?.isSending == true || before?.made?.result is RoomWrite.Unknown) return
        mutableCreations.value += isDirect to RoomCreation()
        session.scope.launch {
            val made = if (isDirect) directMessage(people.single()) else create(name, people, agentKeys)
            val isLeft = mutableCreations.value[isDirect]?.isLeft == true
            if (isLeft) {
                mutableCreations.value -= isDirect
            } else {
                mutableCreations.value += isDirect to RoomCreation(isSending = false, made = made)
            }
        }
    }

    /** The screen is shown (again). */
    fun enterCreate(isDirect: Boolean) {
        mutableCreations.value[isDirect]?.let { mutableCreations.value += isDirect to it.copy(isLeft = false) }
    }

    /** The person left the screen. */
    fun leaveCreate(isDirect: Boolean) {
        val creation = mutableCreations.value[isDirect] ?: return
        if (creation.isSending) mutableCreations.value += isDirect to creation.copy(isLeft = true) else clearCreate(isDirect)
    }

    /** The outcome was acted on. */
    fun clearCreate(isDirect: Boolean) {
        mutableCreations.value -= isDirect
    }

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

    /**
     * Name, topic and visibility; a null one stays as it is. [version] is the room's when editing
     * started, so a change made meanwhile is not overwritten.
     */
    suspend fun update(roomId: String, version: Long, name: String?, topic: String?, visibility: String?): RoomWrite = write {
        relay.updateRoom(session.workspaceId, RoomUpdateRequest(roomId, version, name, topic, visibility))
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
