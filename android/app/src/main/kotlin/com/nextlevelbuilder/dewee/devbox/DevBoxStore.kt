package com.nextlevelbuilder.dewee.devbox

import com.nextlevelbuilder.dewee.core.DevBox
import com.nextlevelbuilder.dewee.core.DevBoxControlRequest
import com.nextlevelbuilder.dewee.core.DevBoxList
import com.nextlevelbuilder.dewee.core.DevBoxState
import com.nextlevelbuilder.dewee.core.DevBoxTaskList
import com.nextlevelbuilder.dewee.network.DevBoxAction
import com.nextlevelbuilder.dewee.network.DevBoxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** The DevBoxes of the open workspace. */
class DevBoxStore(private val session: WorkspaceSession, private val relay: DevBoxRelay) {
    val boxes = LiveRead<DevBoxList>(session, isEmpty = { it.devboxes.isEmpty() && !it.truncated }) {
        relay.devBoxes(session.workspaceId)
    }

    private val details = mutableMapOf<String, DevBoxDetail>()

    /** One box, kept while the workspace is open so that an action under way outlives its screen. */
    fun detail(id: String): DevBoxDetail = details.getOrPut(id) { DevBoxDetail(session, relay, id) }
}

/** What an action left to say, about the box as it was then. */
data class ControlNote(
    val kind: Kind,
    /** The note goes once the box leaves this state; null keeps it until the next action. */
    val state: String? = null,
    val checksWaiting: Boolean = false,
    val requestId: String? = null,
) {
    enum class Kind {
        ON,
        ASLEEP,
        OFF,
        TAKEN,
        STARTING,
        STILL_STARTING,
        START_FAILED,
        KEPT,
        CHANGED,
        BUSY,
        CAPACITY,
        UNAVAILABLE,

        /** It is not known whether the box changed. */
        UNKNOWN,
        NOT_SENT,
        LIMITED,
        DENIED,
        GONE,
        REFUSED,
    }
}

data class ControlState(
    val sending: DevBoxAction? = null,
    /** The server said work is running: waits for the person, with the action and revision they acted on. */
    val confirm: Confirm? = null,
    val note: ControlNote? = null,
    /** The box has to be read again before anything more is offered. */
    val mustRead: Boolean = false,
) {
    data class Confirm(val action: DevBoxAction, val revision: String, val state: String)
}

/**
 * One box, its tasks and what the person asked of it. Each press is sent once; nothing is sent again
 * by itself, and running work is interrupted only after the person said so.
 */
class DevBoxDetail(private val session: WorkspaceSession, private val relay: DevBoxRelay, private val id: String) {
    val box = LiveRead<DevBox>(session) { relay.devBox(session.workspaceId, id) }
    val tasks = LiveRead<DevBoxTaskList>(session, isEmpty = { it.tasks.isEmpty() }) { relay.devBoxTasks(session.workspaceId, id) }

    private val mutableControl = MutableStateFlow(ControlState())
    val control: StateFlow<ControlState> = mutableControl.asStateFlow()

    private var following: Job? = null
    private var isShown = false

    private val shownBox: DevBox? get() = (box.state.value as? LoadState.Content)?.value

    private fun set(change: (ControlState) -> ControlState) {
        mutableControl.value = change(mutableControl.value)
    }

    fun onShown() {
        isShown = true
        box.refresh()
        tasks.refresh()
        if (following?.isActive != true) follow()
    }

    fun onHidden() {
        isShown = false
        following?.cancel()
    }

    /** Sends one action for the box as it is shown. */
    fun press(action: DevBoxAction) {
        val shown = shownBox ?: return
        val current = control.value
        val revision = shown.revision ?: return
        if (!shown.canControl || current.sending != null || current.confirm != null || current.mustRead) return
        send(action, revision, shown.state, interrupt = false)
    }

    /** The person said to interrupt the work. It names the state they acted on, not a later one. */
    fun confirm() {
        val asked = control.value.confirm ?: return
        send(asked.action, asked.revision, asked.state, interrupt = true)
    }

    /** The person let the work go on. */
    fun keep() {
        val asked = control.value.confirm ?: return
        set { ControlState(note = ControlNote(ControlNote.Kind.KEPT, state = asked.state)) }
    }

    private fun send(action: DevBoxAction, revision: String, pressedIn: String, interrupt: Boolean) {
        set { ControlState(sending = action) }
        session.scope.launch {
            val request = DevBoxControlRequest(revision, interrupt.takeIf { it })
            try {
                val done = session.confirmed { relay.controlDevBox(session.workspaceId, id, action, request) }
                if (done.devbox.id != id) return@launch fail(ControlNote.Kind.UNKNOWN, pressedIn, null)
                // `confirmed` asked for a new read; the answer is newer than anything shown before it.
                box.replace(done.devbox)
                box.refresh()
                tasks.refresh()
                val state = done.devbox.lifecycle
                val kind = when {
                    action == DevBoxAction.WAKE && state == DevBoxState.PROVISIONING -> ControlNote.Kind.STARTING
                    state == DevBoxState.READY -> ControlNote.Kind.ON
                    state == DevBoxState.SLEEPING -> ControlNote.Kind.ASLEEP
                    state == DevBoxState.STOPPED -> ControlNote.Kind.OFF
                    else -> ControlNote.Kind.TAKEN
                }
                set { ControlState(note = ControlNote(kind, done.devbox.state, done.checksWaiting)) }
                if (kind == ControlNote.Kind.STARTING) follow()
            } catch (e: RelayError) {
                if (e is RelayError.Server && e.code == "devbox_tasks_running" && action != DevBoxAction.WAKE && !interrupt) {
                    set { ControlState(confirm = ControlState.Confirm(action, revision, pressedIn)) }
                } else {
                    fail(failureOf(e), pressedIn, e.requestId)
                }
            }
        }
    }

    private fun failureOf(error: RelayError): ControlNote.Kind = when (error) {
        is RelayError.SignedOut -> ControlNote.Kind.DENIED
        is RelayError.Network -> if (error.mayHaveReachedServer) ControlNote.Kind.UNKNOWN else ControlNote.Kind.NOT_SENT
        is RelayError.Malformed -> ControlNote.Kind.UNKNOWN
        is RelayError.Server -> when {
            error.code == "devbox_changed" || error.code == "conflict" -> ControlNote.Kind.CHANGED
            error.code == "devbox_busy" -> ControlNote.Kind.BUSY
            error.code == "devbox_capacity" -> ControlNote.Kind.CAPACITY
            error.reason == "devbox_unavailable" -> ControlNote.Kind.UNAVAILABLE
            error.status == 429 -> ControlNote.Kind.LIMITED
            error.status == 401 || error.status == 403 -> ControlNote.Kind.DENIED
            error.status == 404 -> ControlNote.Kind.GONE
            error.status in 400..499 && error.status != 408 -> ControlNote.Kind.REFUSED
            // `devbox_result_unknown`, and every other failure that cannot rule out that it ran.
            else -> ControlNote.Kind.UNKNOWN
        }
    }

    /** After a refusal or a lost answer the box is read before anything more is offered. */
    private fun fail(kind: ControlNote.Kind, pressedIn: String, requestId: String?) {
        val mustRead = kind != ControlNote.Kind.NOT_SENT && kind != ControlNote.Kind.LIMITED
        val note = ControlNote(kind, state = pressedIn.takeIf { kind in ABOUT_PRESSED_STATE }, requestId = requestId)
        set { ControlState(note = note, mustRead = mustRead) }
        if (mustRead) readAgain()
        tasks.refresh()
    }

    /** Reads the box; only a read that succeeded lets the person act again. */
    fun readAgain() {
        box.refresh()
        session.scope.launch {
            box.isRefreshing.first { !it }
            val state = box.state.first { it != LoadState.Loading }
            if (state is LoadState.Content && state.problem == null) set { it.copy(mustRead = false) }
        }
    }

    /** A box that is starting is read every few seconds while it is looked at, for a bounded time. */
    private fun follow() {
        following?.cancel()
        following = session.scope.launch {
            var waited = 0.seconds
            box.state.first { it != LoadState.Loading }
            // What was kept from an earlier look may be behind: decide by the read under way.
            box.isRefreshing.first { !it }
            while (isShown && shownBox?.lifecycle == DevBoxState.PROVISIONING && waited < FOLLOW_LIMIT) {
                delay(FOLLOW_EVERY)
                waited += FOLLOW_EVERY
                box.refresh()
                box.isRefreshing.first { !it }
            }
            val note = control.value.note?.takeIf { it.kind == ControlNote.Kind.STARTING } ?: return@launch
            val next = when (shownBox?.lifecycle) {
                DevBoxState.PROVISIONING -> ControlNote(ControlNote.Kind.STILL_STARTING, note.state).takeIf { waited >= FOLLOW_LIMIT }
                DevBoxState.READY -> ControlNote(ControlNote.Kind.ON, DevBoxState.READY.wire)
                DevBoxState.FAILED -> ControlNote(ControlNote.Kind.START_FAILED, DevBoxState.FAILED.wire)
                else -> null
            }
            if (next != null) set { it.copy(note = next) }
        }
    }

    companion object {
        val FOLLOW_EVERY = 5.seconds
        val FOLLOW_LIMIT = 10.minutes

        /** Failures that make sense only while the box is in the state the button was pressed in. */
        private val ABOUT_PRESSED_STATE =
            setOf(ControlNote.Kind.BUSY, ControlNote.Kind.CAPACITY, ControlNote.Kind.UNAVAILABLE)
    }
}
