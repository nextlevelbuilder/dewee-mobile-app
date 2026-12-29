package com.nextlevelbuilder.dewee.agents

import com.nextlevelbuilder.dewee.core.AgentApproval
import com.nextlevelbuilder.dewee.core.AgentChangeAnswer
import com.nextlevelbuilder.dewee.core.AgentChangeKind
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.network.AgentAdminRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.writeProblemOf
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

sealed interface ChangePhase {
    data object Sending : ChangePhase

    data object Done : ChangePhase

    /** An approval has to be decided first. [askedAgain] once it was sent with the approval and still waits. */
    data class Waiting(val approval: AgentApproval, val askedAgain: Boolean) : ChangePhase

    data class Failed(val problem: WriteProblem, val requestId: String?) : ChangePhase
}

data class AgentChange(
    val kind: AgentChangeKind,
    val agent: String?,
    val body: JsonObject,
    /** Kept for the whole change: a retry and the resubmission after approval send it again. */
    val key: IdempotencyKey,
    val approvalId: String?,
    val phase: ChangePhase,
)

/**
 * The agent changes of the open workspace, at most one per agent and kind. It outlives the screen,
 * so a change that waits for an approval is still there after the person has decided it. Nothing is
 * saved to disk.
 */
class AgentAdminStore(private val session: WorkspaceSession, private val relay: AgentAdminRelay) {
    private val mutableChanges = MutableStateFlow<Map<String, AgentChange>>(emptyMap())
    val changes: StateFlow<Map<String, AgentChange>> = mutableChanges.asStateFlow()

    fun submit(kind: AgentChangeKind, agent: String?, body: JsonObject) {
        val before = mutableChanges.value[id(kind, agent)]
        if (before?.phase == ChangePhase.Sending) return
        val same = before?.takeIf { it.body == body && (it.phase as? ChangePhase.Failed)?.problem?.canRetry == true }
        send(same ?: AgentChange(kind, agent, body, IdempotencyKey.create(), approvalId = null, ChangePhase.Sending))
    }

    /** The same change again, under the same key. */
    fun retry(id: String) {
        val change = mutableChanges.value[id] ?: return
        if ((change.phase as? ChangePhase.Failed)?.problem?.canRetry == true) send(change)
    }

    /** Sends the change again with its approval, after the person says it was decided. */
    fun finish(id: String) {
        val change = mutableChanges.value[id] ?: return
        val waiting = change.phase as? ChangePhase.Waiting ?: return
        if (!waiting.approval.denyOnly) send(change.copy(approvalId = waiting.approval.approvalId))
    }

    fun dismiss(id: String) = mutableChanges.update { all ->
        if (all[id]?.phase == ChangePhase.Sending) all else all - id
    }

    private fun send(change: AgentChange) {
        val id = id(change.kind, change.agent)
        val sending = change.copy(phase = ChangePhase.Sending)
        mutableChanges.update { it + (id to sending) }
        val body = change.approvalId?.let { JsonObject(change.body + ("approval_id" to JsonPrimitive(it))) } ?: change.body
        session.scope.launch {
            val phase = try {
                val answer = session.confirmed {
                    relay.changeAgent(session.workspaceId, change.kind, change.agent, body, change.key)
                }
                when (answer) {
                    is AgentChangeAnswer.Done -> ChangePhase.Done
                    is AgentChangeAnswer.Waiting -> ChangePhase.Waiting(answer.approval, askedAgain = change.approvalId != null)
                }
            } catch (e: RelayError) {
                ChangePhase.Failed(writeProblemOf(e), e.requestId)
            }
            mutableChanges.update { if (it[id] === sending) it + (id to sending.copy(phase = phase)) else it }
        }
    }

    companion object {
        fun id(kind: AgentChangeKind, agent: String?): String = "${kind.name}:${agent.orEmpty()}"
    }
}
