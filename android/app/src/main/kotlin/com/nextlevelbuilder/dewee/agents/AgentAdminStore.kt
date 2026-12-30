package com.nextlevelbuilder.dewee.agents

import com.nextlevelbuilder.dewee.core.AgentApproval
import com.nextlevelbuilder.dewee.core.AgentChangeAnswer
import com.nextlevelbuilder.dewee.core.AgentChangeKind
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.RelayJson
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
import kotlinx.serialization.Serializable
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
    /** Some attempt under [key] was not confirmed, so it may have happened. */
    val mayHaveRun: Boolean = false,
    /** Its banner was dismissed; only the key is kept, for the same words sent again. */
    val isHidden: Boolean = false,
)

/** What is kept of a change that is not finished; no secrets are part of one. */
@Serializable
private data class SavedChange(
    val kind: String,
    val agent: String? = null,
    val body: JsonObject,
    val key: String,
    val approvalId: String? = null,
    val approval: AgentApproval? = null,
    val askedAgain: Boolean = false,
    val problem: String? = null,
    val requestId: String? = null,
    val mayHaveRun: Boolean = false,
    val isHidden: Boolean = false,
)

/**
 * The agent changes of the open workspace, at most one per agent and kind. It outlives the screen,
 * so a change that waits for an approval is still there after the person has decided it. An
 * unfinished change is also written to [saved] under its workspace, so it survives the process;
 * the sign-in's end removes it with the drafts.
 */
class AgentAdminStore(
    private val session: WorkspaceSession,
    private val relay: AgentAdminRelay,
    private val saved: ChatDraftStore? = null,
) {
    private val prefix = ChatDraftStore.key(session.workspaceId, "${ChatDraftStore.AGENT_CHANGE}\u001F")
    private val mutableChanges = MutableStateFlow(restore())
    val changes: StateFlow<Map<String, AgentChange>> = mutableChanges.asStateFlow()

    fun submit(kind: AgentChangeKind, agent: String?, body: JsonObject) {
        val before = mutableChanges.value[id(kind, agent)]
        if (before?.phase == ChangePhase.Sending) return
        val same = before?.takeIf { it.body == body && (it.phase as? ChangePhase.Failed)?.problem?.canRetry == true }
        send(same?.copy(isHidden = false) ?: AgentChange(kind, agent, body, IdempotencyKey.create(), approvalId = null, ChangePhase.Sending))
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

    fun dismiss(id: String) {
        val change = mutableChanges.value[id] ?: return
        val failed = change.phase as? ChangePhase.Failed
        when {
            change.phase == ChangePhase.Sending -> Unit
            // What may have happened keeps its key, so the same words do not make a second one.
            failed != null && failed.problem.canRetry && change.mayHaveRun -> store(id, change.copy(isHidden = true))
            else -> {
                mutableChanges.update { it - id }
                save(id, "")
            }
        }
    }

    private fun send(change: AgentChange) {
        val id = id(change.kind, change.agent)
        val sending = change.copy(phase = ChangePhase.Sending)
        store(id, sending)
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
            if (mutableChanges.value[id] !== sending) return@launch
            val problem = (phase as? ChangePhase.Failed)?.problem
            val unconfirmed = problem == WriteProblem.UNCONFIRMED || problem == WriteProblem.IN_PROGRESS
            store(id, sending.copy(phase = phase, mayHaveRun = sending.mayHaveRun || unconfirmed))
        }
    }

    private fun store(id: String, change: AgentChange) {
        mutableChanges.update { it + (id to change) }
        save(id, encode(change))
    }

    /** A workspace that was left has nothing more to keep on this device. */
    private fun save(id: String, value: String) {
        if (session.isOpen) saved?.setDraft(value, prefix + id)
    }

    /** Blank for a change that is over, which removes what was saved of it. */
    private fun encode(change: AgentChange): String {
        val phase = change.phase
        val waiting = phase as? ChangePhase.Waiting
        val failed = phase as? ChangePhase.Failed
        if (phase == ChangePhase.Done || failed?.problem?.canRetry == false) return ""
        val entry = SavedChange(
            kind = change.kind.name,
            agent = change.agent,
            body = change.body,
            key = change.key.value,
            approvalId = change.approvalId,
            approval = waiting?.approval,
            askedAgain = waiting?.askedAgain == true,
            // A change that is out when the process ends is not confirmed.
            problem = if (waiting == null) (failed?.problem ?: WriteProblem.UNCONFIRMED).name else null,
            requestId = failed?.requestId,
            mayHaveRun = change.mayHaveRun || phase == ChangePhase.Sending,
            isHidden = change.isHidden,
        )
        return RelayJson.json.encodeToString(SavedChange.serializer(), entry)
    }

    private fun restore(): Map<String, AgentChange> = saved?.entries(prefix).orEmpty().mapNotNull { (id, text) ->
        try {
            val entry = RelayJson.json.decodeFromString(SavedChange.serializer(), text)
            val phase = entry.approval?.let { ChangePhase.Waiting(it, entry.askedAgain) }
                ?: ChangePhase.Failed(WriteProblem.valueOf(checkNotNull(entry.problem)), entry.requestId)
            id to AgentChange(
                AgentChangeKind.valueOf(entry.kind), entry.agent, entry.body, IdempotencyKey(entry.key),
                entry.approvalId, phase, entry.mayHaveRun, entry.isHidden,
            )
        } catch (e: IllegalArgumentException) {
            null
        } catch (e: IllegalStateException) {
            null
        }
    }.toMap()

    companion object {
        fun id(kind: AgentChangeKind, agent: String?): String = "${kind.name}:${agent.orEmpty()}"
    }
}
