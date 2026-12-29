package com.nextlevelbuilder.dewee.automation

import com.nextlevelbuilder.dewee.core.AutomationState
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.network.AutomationRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** What the status read says; the two refusals a person can understand are states of their own. */
sealed interface AutomationView {
    data class Known(val state: AutomationState) : AutomationView

    /** This sign-in was made without `workspace_controls`; signing in again adds it. */
    data object NeedsSignIn : AutomationView

    /** The workspace has Pause all switched off. */
    data object Off : AutomationView
}

enum class AutomationAction { PAUSE, RESUME }

/** How an action the person confirmed ended, when it did not end as asked. */
enum class AutomationProblem {
    /** It may or may not have happened; the status is read again before a retry. */
    UNCONFIRMED,

    /** Nothing left the device. */
    NOT_SENT,
    RATE_LIMITED,

    /** Another change of the automations is running. */
    BUSY,

    /** Today's spending limit is reached, so nothing can resume yet. */
    SPEND_LIMIT,
    DENIED,
    NEEDS_SIGN_IN,
    UNAVAILABLE,
    REFUSED,
    ;

    /** Whether the same action is worth sending again under its own key. */
    val canRetry: Boolean get() = this == UNCONFIRMED || this == NOT_SENT || this == RATE_LIMITED
}

data class AutomationChange(
    val action: AutomationAction,
    /** One for the whole action: a retry sends it again, a new action makes a new one. */
    val key: IdempotencyKey = IdempotencyKey.create(),
    val isSending: Boolean = false,
    /** Set when the server confirmed the action. */
    val done: AutomationState? = null,
    val problem: AutomationProblem? = null,
    val requestId: String? = null,
) {
    val isAsking: Boolean get() = !isSending && done == null && problem == null
}

/** "Pause all" and "Resume" of the open workspace. Only the server's own answer says it happened. */
class AutomationStore(private val session: WorkspaceSession, private val relay: AutomationRelay) {
    val status = LiveRead<AutomationView>(session) { read() }

    private val mutableChange = MutableStateFlow<AutomationChange?>(null)
    val change: StateFlow<AutomationChange?> = mutableChange.asStateFlow()

    /** The person tapped Pause all or Resume; nothing is sent before [confirm]. */
    fun ask(action: AutomationAction) {
        if (change.value?.isSending == true) return
        mutableChange.value = AutomationChange(action)
    }

    fun dismiss() {
        if (change.value?.isSending != true) mutableChange.value = null
    }

    fun confirm() {
        val asked = change.value ?: return
        if (asked.isAsking) send(asked)
    }

    /** The same action again, under the same key. */
    fun retry() {
        val failed = change.value ?: return
        if (!failed.isSending && failed.problem?.canRetry == true) send(failed)
    }

    private fun send(asked: AutomationChange) {
        val sending = asked.copy(isSending = true, problem = null, requestId = null)
        mutableChange.value = sending
        session.scope.launch {
            val ended = try {
                val state = session.confirmed {
                    when (asked.action) {
                        AutomationAction.PAUSE -> relay.pauseAllAutomations(session.workspaceId, asked.key)
                        AutomationAction.RESUME -> relay.resumeAutomations(session.workspaceId, asked.key)
                    }
                }
                if (state.active == (asked.action == AutomationAction.PAUSE)) {
                    asked.copy(done = state)
                } else {
                    asked.copy(problem = AutomationProblem.UNCONFIRMED)
                }
            } catch (e: RelayError) {
                // What happened is read from the server; it also closes the screen when access ended.
                status.refresh()
                asked.copy(problem = problemOf(e), requestId = e.requestId)
            }
            if (change.value === sending) mutableChange.value = ended
        }
    }

    private suspend fun read(): AutomationView = try {
        AutomationView.Known(relay.automationStatus(session.workspaceId))
    } catch (e: RelayError.Server) {
        when (e.code) {
            "scope_required" -> AutomationView.NeedsSignIn
            "client_unavailable" -> AutomationView.Off
            else -> throw e
        }
    }

    private fun problemOf(error: RelayError): AutomationProblem = when (error) {
        is RelayError.Network -> if (error.mayHaveReachedServer) AutomationProblem.UNCONFIRMED else AutomationProblem.NOT_SENT
        is RelayError.Malformed -> AutomationProblem.UNCONFIRMED
        is RelayError.SignedOut -> AutomationProblem.NEEDS_SIGN_IN
        is RelayError.Server -> when {
            error.code == "workspace_spend_exhausted" -> AutomationProblem.SPEND_LIMIT
            error.code == "scope_required" -> AutomationProblem.NEEDS_SIGN_IN
            error.code == "client_unavailable" -> AutomationProblem.UNAVAILABLE
            error.status == 401 -> AutomationProblem.NEEDS_SIGN_IN
            error.status == 403 -> AutomationProblem.DENIED
            error.status == 409 -> AutomationProblem.BUSY
            error.status == 429 -> AutomationProblem.RATE_LIMITED
            error.status >= 500 -> AutomationProblem.UNCONFIRMED
            else -> AutomationProblem.REFUSED
        }
    }
}
