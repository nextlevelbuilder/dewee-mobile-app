package com.nextlevelbuilder.dewee.rooms

import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.RoomAcceptRequest
import com.nextlevelbuilder.dewee.core.RoomPageRequest
import com.nextlevelbuilder.dewee.core.RoomReadRequest
import com.nextlevelbuilder.dewee.core.RoomSendRequest
import com.nextlevelbuilder.dewee.core.RoomVisibility
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.RoomRelay
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.problemOf
import java.util.UUID
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * What the person is writing in one room, kept in memory while the workspace is open. The words and
 * who may read them stay together: a private draft is never offered again as a public one.
 */
data class RoomDraft(
    val text: String = "",
    val isPrivate: Boolean = false,
    val recipients: Set<String> = emptySet(),
    val replyToId: String? = null,
    val isSending: Boolean = false,
    /** A send whose outcome is unknown; a retry is exactly this. */
    val uncertain: RoomSendRequest? = null,
    /** The server holds other words under the same message id, so this one is never sent again. */
    val isConflict: Boolean = false,
    val failure: SendFailure? = null,
    /** The send that is out now. */
    val inFlight: RoomSendRequest? = null,
) {
    /** Nothing can be changed while a send is out or undecided. */
    val isLocked: Boolean get() = isSending || uncertain != null
}

data class SendFailure(val isRateLimit: Boolean, val requestId: String?)

/** Whether the person may still see what was read; anything here removes it. */
internal fun RelayError.endsRoomAccess(): Boolean = when (this) {
    is RelayError.SignedOut -> true
    is RelayError.Server -> kind in setOf(
        RelayErrorKind.SIGNED_OUT,
        RelayErrorKind.DENIED,
        RelayErrorKind.NOT_A_MEMBER,
        RelayErrorKind.NOT_FOUND,
        RelayErrorKind.UNSUPPORTED,
        RelayErrorKind.INVALID,
    )
    is RelayError.Network, is RelayError.Malformed -> false
}

/**
 * One open room. [follow] reads it and then keeps asking for what is new while the screen is
 * visible; it is cancelled when the screen is not. Lost access, an expired cursor and a changed
 * policy drop everything that was read.
 */
class RoomConversation internal constructor(
    private val session: WorkspaceSession,
    private val relay: RoomRelay,
    val roomId: String,
    private val drafts: MutableStateFlow<Map<String, RoomDraft>>,
    /** A draft changed, or (null) is gone. */
    private val onDraft: (String, RoomDraft?) -> Unit = { _, _ -> },
    private val newMessageId: () -> String = { UUID.randomUUID().toString() },
) {
    data class State(
        val feed: RoomFeed? = null,
        /** The last read failed. With [feed] it may be out of date; without it, this is why. */
        val problem: Problem? = null,
        val isLoadingOlder: Boolean = false,
        /** Tasks whose result is being accepted, and those where that was not confirmed. */
        val accepting: Set<String> = emptySet(),
        val acceptFailed: Set<String> = emptySet(),
    )

    private val reader = RoomReader(relay, session.workspaceId, roomId)
    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var lastRead = 0L
    private var seen = 0L
    private var wantsOlder = false
    private var wantsReset = false
    private var halted = false
    private var failures = 0

    val draft: RoomDraft get() = drafts.value[roomId] ?: RoomDraft()

    private fun edit(change: (RoomDraft) -> RoomDraft) {
        drafts.update { it + (roomId to change(it[roomId] ?: RoomDraft())) }
        onDraft(roomId, drafts.value[roomId])
    }

    fun write(text: String) {
        if (!draft.isLocked) edit { it.copy(text = text.take(RoomSendRequest.MAX_BODY), failure = null) }
    }

    /** Changing who may read starts the choice of people over. */
    fun setPrivate(isPrivate: Boolean) {
        if (!draft.isLocked) edit { it.copy(isPrivate = isPrivate, recipients = emptySet()) }
    }

    fun toggleRecipient(userId: String) {
        if (!draft.isLocked) edit { it.copy(recipients = if (userId in it.recipients) it.recipients - userId else it.recipients + userId) }
    }

    fun replyTo(messageId: String?) {
        if (!draft.isLocked) edit { it.copy(replyToId = messageId) }
    }

    fun discard() {
        drafts.update { it - roomId }
        onDraft(roomId, null)
    }

    /** Whether Send would send: something to say, and a private message has people who may read it. */
    fun canSend(draft: RoomDraft, selfUserId: String): Boolean {
        val feed = state.value.feed ?: return false
        if (draft.isSending || draft.isConflict || !feed.room.canSend) return false
        if (draft.uncertain != null) return true
        if (draft.text.isBlank()) return false
        if (!draft.isPrivate) return true
        val others = feed.members.map { it.userId }.toSet() - selfUserId
        return draft.recipients.size in 1..RoomSendRequest.MAX_RECIPIENTS && others.containsAll(draft.recipients)
    }

    fun send(selfUserId: String) {
        val draft = draft
        if (!canSend(draft, selfUserId)) return
        val request = draft.uncertain ?: RoomSendRequest(
            roomId = roomId,
            body = draft.text,
            clientMessageId = newMessageId(),
            visibility = if (draft.isPrivate) RoomVisibility.PRIVATE else RoomVisibility.PUBLIC,
            recipientUserIds = if (draft.isPrivate) draft.recipients.toList() else null,
            replyToId = draft.replyToId,
        )
        val epoch = state.value.feed?.room?.policyEpoch
        edit { it.copy(isSending = true, inFlight = request, failure = null) }
        session.scope.launch { deliver(request, isRetry = draft.uncertain != null, epoch = epoch) }
    }

    private suspend fun deliver(request: RoomSendRequest, isRetry: Boolean, epoch: Long?) {
        try {
            val arrived = session.confirmed {
                if (isRetry) {
                    val page = relay.roomMessages(session.workspaceId, RoomPageRequest(roomId))
                    if (page.policyEpoch != epoch) return@confirmed false
                    if (page.messages.any { it.clientMessageId == request.clientMessageId }) return@confirmed true
                }
                val sent = relay.sendRoomMessage(session.workspaceId, request)
                if (sent.message.clientMessageId != request.clientMessageId) throw RelayError.Malformed(null, null)
                true
            }
            if (arrived) {
                discard()
                refresh()
            } else {
                edit { it.copy(isSending = false) }
                reload()
            }
        } catch (e: RelayError) {
            val server = e as? RelayError.Server
            val isUnknown = when (e) {
                is RelayError.Network -> e.mayHaveReachedServer
                is RelayError.Malformed -> true
                is RelayError.Server -> e.status >= 500
                is RelayError.SignedOut -> false
            }
            edit {
                when {
                    server?.code == "idempotency_conflict" -> it.copy(isSending = false, uncertain = request, isConflict = true)
                    // An earlier attempt is still undecided, whatever this one was refused for.
                    isUnknown || isRetry -> it.copy(isSending = false, uncertain = request)
                    else -> it.copy(isSending = false, failure = SendFailure(server?.status == 429, e.requestId))
                }
            }
            if (e.endsRoomAccess() && server?.kind != RelayErrorKind.INVALID) reload() else refresh()
        }
    }

    fun accept(taskId: String) {
        if (taskId in state.value.accepting) return
        mutableState.update { it.copy(accepting = it.accepting + taskId, acceptFailed = it.acceptFailed - taskId) }
        session.scope.launch {
            try {
                session.confirmed { relay.acceptRoomResult(session.workspaceId, RoomAcceptRequest(roomId, taskId)) }
                refresh()
            } catch (e: RelayError) {
                mutableState.update { it.copy(accepting = it.accepting - taskId, acceptFailed = it.acceptFailed + taskId) }
                if (e.endsRoomAccess()) reload() else refresh()
            }
        }
    }

    /** The person has the newest message on screen. */
    fun markSeen() {
        val latest = state.value.feed?.latest ?: return
        if (latest <= maxOf(seen, lastRead)) return
        seen = latest
        refresh()
    }

    fun loadOlder() {
        if (state.value.feed?.older == null) return
        wantsOlder = true
        mutableState.update { it.copy(isLoadingOlder = true) }
        refresh()
    }

    /** Asks for what is new without waiting for the next round. */
    fun refresh() {
        wake.trySend(Unit)
    }

    /** Drops what was read and reads the room again. */
    fun reload() {
        wantsReset = true
        refresh()
    }

    private fun purge(problem: Problem? = null) {
        lastRead = 0
        seen = 0
        wantsOlder = false
        mutableState.value = State(problem = problem)
    }

    /** Runs until cancelled. */
    suspend fun follow() {
        // A read of older messages that was cut off when the screen was left is asked for again.
        if (state.value.isLoadingOlder) wantsOlder = true
        while (true) {
            if (wantsReset) {
                wantsReset = false
                halted = false
                failures = 0
                purge()
            }
            if (halted) {
                wake.receive()
                continue
            }
            var wait = POLL_MILLIS
            var held = 0L
            try {
                if (step()) wait = 0
                failures = 0
            } catch (_: PolicyChanged) {
                edit { it.copy(replyToId = null) }
                purge()
                // A room that keeps changing is asked at the pace of any other failure.
                if (++failures >= MAX_QUICK_RELOADS) wait = backoff() else wait = 0
            } catch (_: BrokenFeed) {
                halted = true
                purge(LoadState.Failed(RelayErrorKind.UNKNOWN, null))
            } catch (e: RelayError) {
                failures++
                // A receipt that failed must not hold back the next check of access and messages.
                seen = lastRead
                wantsOlder = false
                val server = e as? RelayError.Server
                when {
                    server?.status == 410 && state.value.feed != null -> {
                        purge()
                        wait = 0
                    }
                    e.endsRoomAccess() -> {
                        halted = true
                        discard()
                        purge(problemOf(e))
                    }
                    e is RelayError.Malformed -> {
                        halted = true
                        purge(problemOf(e))
                    }
                    else -> {
                        wait = backoff()
                        held = (server?.retryAfterSeconds ?: 0) * 1000
                        mutableState.update { it.copy(problem = problemOf(e), isLoadingOlder = false) }
                    }
                }
            }
            // A wait the server asked for is not cut short by anything the person does.
            if (held > 0) delay(held)
            val rest = wait - held
            if (rest > 0) withTimeoutOrNull(rest) { wake.receive() }
        }
    }

    private fun backoff(): Long = minOf(MAX_BACKOFF_MILLIS, 2_000L shl minOf(4, failures))

    /** One round. True when the next should follow at once. */
    private suspend fun step(): Boolean {
        val feed = state.value.feed
        if (feed == null) {
            val opened = reader.open()
            lastRead = opened.room.lastReadPublicSeq
            publish(opened)
            return false
        }
        if (wantsOlder) {
            wantsOlder = false
            publish(reader.older(feed))
            mutableState.update { it.copy(isLoadingOlder = false) }
            return true
        }
        if (seen > lastRead) {
            val seq = seen
            relay.markRoomRead(session.workspaceId, RoomReadRequest(roomId, seq))
            lastRead = seq
            session.requestRefresh()
            return true
        }
        val step = reader.sync(feed)
        lastRead = maxOf(lastRead, step.feed.room.lastReadPublicSeq)
        publish(step.feed)
        return step.hasMore
    }

    private fun publish(feed: RoomFeed) {
        mutableState.update { it.copy(feed = feed, problem = null) }
        // A send that shows up in the room arrived, whatever the answer to it was.
        val pending = draft.uncertain ?: return
        if (!draft.isConflict && feed.messages.any { it.clientMessageId == pending.clientMessageId }) discard()
    }

    companion object {
        const val POLL_MILLIS = 3_000L
        const val MAX_BACKOFF_MILLIS = 30_000L
        private const val MAX_QUICK_RELOADS = 3
    }
}
