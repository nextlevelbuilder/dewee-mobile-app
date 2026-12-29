package com.nextlevelbuilder.dewee.integrations

import com.nextlevelbuilder.dewee.core.Connector
import com.nextlevelbuilder.dewee.core.GoogleStatus
import com.nextlevelbuilder.dewee.core.HandoffLinks
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.SheetPreset
import com.nextlevelbuilder.dewee.core.SourceBindingList
import com.nextlevelbuilder.dewee.network.IntegrationRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.writeProblemOf
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * One step a person asked for that may continue in the system browser. [page] is the sign-in page
 * still to finish, and [opens] is true until the screen has opened it once.
 */
data class BrowserStep(
    val isBusy: Boolean = false,
    val problem: WriteProblem? = null,
    val requestId: String? = null,
    val page: String? = null,
    val opens: Boolean = false,
)

/** Reconnecting a connector: the server answers a console page, and the person finishes there. */
class ReconnectStore(
    private val session: WorkspaceSession,
    private val relay: IntegrationRelay,
    private val consoleOrigin: suspend () -> String?,
) {
    private val mutableSteps = MutableStateFlow<Map<String, BrowserStep>>(emptyMap())
    val steps: StateFlow<Map<String, BrowserStep>> = mutableSteps.asStateFlow()

    /** One per connector until a page was answered, so a retry asks for the same link. */
    private val keys = mutableMapOf<String, IdempotencyKey>()

    fun reconnect(connector: Connector, serverHost: String) {
        val id = connector.id
        if (mutableSteps.value[id]?.isBusy == true) return
        put(id, BrowserStep(isBusy = true))
        val key = keys.getOrPut(id) { IdempotencyKey.create() }
        session.scope.launch {
            val step = try {
                // Read first: without it a console on another host would be refused.
                val console = consoleOrigin()
                val link = relay.reconnectConnector(session.workspaceId, id, key).handoffUrl
                keys.remove(id)
                if (HandoffLinks.isConsole(link, serverHost, console)) {
                    BrowserStep(page = link, opens = true)
                } else {
                    BrowserStep(problem = WriteProblem.UNSAFE_LINK)
                }
            } catch (e: RelayError) {
                val problem = writeProblemOf(e)
                if (!problem.canRetry) keys.remove(id)
                BrowserStep(problem = problem, requestId = e.requestId)
            }
            put(id, step)
        }
    }

    fun opened(connectorId: String) = mutableSteps.update { all ->
        val step = all[connectorId] ?: return@update all
        all + (connectorId to step.copy(opens = false))
    }

    private fun put(id: String, step: BrowserStep) = mutableSteps.update { it + (id to step) }
}

/** A sheet the person is choosing on Google's picker. */
data class SheetPick(
    val pickId: String?,
    val step: BrowserStep,
    /** `pending`, `completed`, `failed` or `expired`; null until the picker was started. */
    val status: String? = null,
)

/** The person's own Google connection, the sheet they are picking and the sources agents may read. */
class SourcesStore(private val session: WorkspaceSession, private val relay: IntegrationRelay) {
    val google = LiveRead<GoogleStatus>(session) { relay.googleStatus(session.workspaceId) }
    val bindings = LiveRead<SourceBindingList>(session) { relay.sourceBindings(session.workspaceId) }

    private val mutableStep = MutableStateFlow(BrowserStep())
    val step: StateFlow<BrowserStep> = mutableStep.asStateFlow()

    private val mutablePick = MutableStateFlow<SheetPick?>(null)
    val pick: StateFlow<SheetPick?> = mutablePick.asStateFlow()

    init {
        // Coming back from the browser is a refresh, which is when the picker may be done.
        session.onRefresh { if (pick.value?.status == PENDING) checkPick() }
    }

    fun connect() = run {
        val link = relay.connectGoogle(session.workspaceId).authorizationUrl
        if (HandoffLinks.isGoogleSignIn(link)) BrowserStep(page = link, opens = true) else BrowserStep(problem = WriteProblem.UNSAFE_LINK)
    }

    fun confirm() = run {
        relay.confirmGoogle(session.workspaceId)
        BrowserStep()
    }

    fun cancel() = run {
        relay.cancelGoogle(session.workspaceId)
        BrowserStep()
    }

    fun disconnect() = run {
        relay.disconnectGoogle(session.workspaceId)
        BrowserStep()
    }

    fun opened() = mutableStep.update { it.copy(opens = false) }

    private fun run(write: suspend () -> BrowserStep) {
        if (step.value.isBusy) return
        mutableStep.value = BrowserStep(isBusy = true)
        session.scope.launch {
            mutableStep.value = try {
                session.confirmed(write)
            } catch (e: RelayError) {
                BrowserStep(problem = writeProblemOf(e), requestId = e.requestId)
            }
        }
    }

    fun startPick(name: String, preset: SheetPreset) {
        if (pick.value?.step?.isBusy == true) return
        mutablePick.value = SheetPick(pickId = null, step = BrowserStep(isBusy = true))
        session.scope.launch {
            mutablePick.value = try {
                val started = relay.startSheetPick(session.workspaceId, name, preset)
                if (HandoffLinks.isSheetPicker(started.pickerUrl)) {
                    SheetPick(started.pickId, BrowserStep(page = started.pickerUrl, opens = true), status = PENDING)
                } else {
                    SheetPick(pickId = null, step = BrowserStep(problem = WriteProblem.UNSAFE_LINK))
                }
            } catch (e: RelayError) {
                SheetPick(pickId = null, step = BrowserStep(problem = writeProblemOf(e), requestId = e.requestId))
            }
        }
    }

    fun checkPick() {
        val asked = pick.value ?: return
        val id = asked.pickId ?: return
        if (asked.step.isBusy) return
        val checking = asked.copy(step = asked.step.copy(isBusy = true, problem = null, requestId = null, opens = false))
        mutablePick.value = checking
        session.scope.launch {
            val next = try {
                val status = relay.sheetPick(session.workspaceId, id).status
                checking.copy(step = checking.step.copy(isBusy = false), status = status)
            } catch (e: RelayError) {
                checking.copy(step = checking.step.copy(isBusy = false, problem = writeProblemOf(e), requestId = e.requestId))
            }
            if (mutablePick.value !== checking) return@launch
            mutablePick.value = next
            if (next.status == "completed") session.requestRefresh()
        }
    }

    fun pickOpened() = mutablePick.update { it?.copy(step = it.step.copy(opens = false)) }

    fun dismissPick() {
        if (pick.value?.step?.isBusy != true) mutablePick.value = null
    }

    private companion object {
        const val PENDING = "pending"
    }
}
