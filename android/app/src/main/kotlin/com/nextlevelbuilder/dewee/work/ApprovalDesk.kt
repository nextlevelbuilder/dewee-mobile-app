package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalDecisionBody
import com.nextlevelbuilder.dewee.core.ApprovalDecisions
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApproveBlockedReason
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** One approval, and whether it was read as someone who may decide it. */
data class ApprovalDetail(val approval: Approval, val canDecide: Boolean)

/** What the person decided, exactly as it is sent. */
data class ApprovalChoice(val approved: Boolean, val body: ApprovalDecisionBody)

/** An approve the server turned down for good; this app does not offer it again. */
data class HeldApprove(
    /** The command it was turned down for; null holds the request whatever its command. */
    val commandHash: String?,
    val blocked: ApproveBlockedReason? = null,
)

/** Why an open request cannot be approved here. A denial may still be possible. */
enum class ApproveOff {
    /** An earlier run of it may already have acted. */
    PRIOR_OUTCOME_UNKNOWN,
    NOT_ACCEPTED,
    COMMAND_HIDDEN,
    REQUESTER_CANNOT_DECIDE,
    DRAFT_CHANGED,
    OPTIMIZER_DRAFT,
    INVALID_SCOPE,
    NOT_ALLOWED,
}

/** Null when [approval] can be approved here. */
fun approveOff(approval: Approval, open: ApprovalActionability.Open, held: HeldApprove?): ApproveOff? = when {
    held != null && held.commandHash == null -> ApproveOff.PRIOR_OUTCOME_UNKNOWN
    held != null && held.commandHash == approval.commandHash -> blockedReason(held.blocked) ?: ApproveOff.NOT_ACCEPTED
    open.canApprove -> null
    approval.command.isBlank() && !approval.isWorkflow -> ApproveOff.COMMAND_HIDDEN
    else -> blockedReason(open.approveBlocked) ?: ApproveOff.NOT_ALLOWED
}

private fun blockedReason(reason: ApproveBlockedReason?): ApproveOff? = when (reason) {
    ApproveBlockedReason.REQUESTER_CANNOT_DECIDE -> ApproveOff.REQUESTER_CANNOT_DECIDE
    ApproveBlockedReason.DRAFT_CHANGED -> ApproveOff.DRAFT_CHANGED
    ApproveBlockedReason.OPTIMIZER_DRAFT -> ApproveOff.OPTIMIZER_DRAFT
    ApproveBlockedReason.INVALID_SCOPE -> ApproveOff.INVALID_SCOPE
    ApproveBlockedReason.UNKNOWN, null -> null
}

/** Whether both are the same request to the person who read it: what runs, where, and what it names. */
fun Approval.isSameRequestAs(other: Approval): Boolean =
    id == other.id && approvalType == other.approvalType && command == other.command && commandHash == other.commandHash &&
        workingDirectory == other.workingDirectory && (!isWorkflow || (summary == other.summary && evidence == other.evidence))

/**
 * Reads and decides single approvals. A decision takes the approval as the person read it: the
 * live one is read again first, and nothing is sent when it is no longer that request.
 */
class ApprovalDesk(
    private val session: WorkspaceSession,
    private val relay: InboxRelay,
    private val now: () -> Instant = Instant::now,
) {
    private val decisions = Decisions<ApprovalChoice>(session)
    val attempts: StateFlow<Map<String, Attempt<ApprovalChoice>>> = decisions.attempts

    private val mutableHeld = MutableStateFlow<Map<String, HeldApprove>>(emptyMap())

    /** Approves that are not offered again, by approval id. */
    val held: StateFlow<Map<String, HeldApprove>> = mutableHeld.asStateFlow()

    suspend fun read(id: String): ApprovalDetail =
        readAsManager(session) { scope -> ApprovalDetail(relay.approval(session.workspaceId, id, scope), scope == ApprovalScope.WORKSPACE) }

    /** False when it cannot be sent as it is, or a decision on it is already under way. */
    fun approve(read: Approval): Boolean {
        val held = held.value[read.id]
        if (held != null && (held.commandHash == null || held.commandHash == read.commandHash)) return false
        return decide(read, approved = true, ApprovalDecisions.approve(read))
    }

    /** A denial needs a readable [reason]; the agent is told it. */
    fun deny(read: Approval, reason: String): Boolean = decide(read, approved = false, ApprovalDecisions.deny(read, reason))

    fun dismiss(id: String) = decisions.dismiss(id)

    private fun decide(read: Approval, approved: Boolean, body: ApprovalDecisionBody?): Boolean {
        if (body == null) return false
        return decisions.start(read.id, ApprovalChoice(approved, body), check = { check(read, approved) }) { key ->
            try {
                val answer = if (approved) {
                    relay.approve(session.workspaceId, read.id, body, key)
                } else {
                    relay.deny(session.workspaceId, read.id, body, key)
                }
                DecisionOutcomes.ofApproval(approved, answer)
            } catch (e: RelayError.Server) {
                if (approved) hold(read, DecisionOutcomes.ofRefusal(e.status, e.code, e.reason))
                throw e
            }
        }
    }

    private suspend fun check(read: Approval, approved: Boolean): DecisionOutcome? {
        val live = relay.approval(session.workspaceId, read.id, ApprovalScope.WORKSPACE)
        return when (val open = live.actionabilityAt(now(), canDecide = true)) {
            ApprovalActionability.Expired -> DecisionOutcome.Expired
            ApprovalActionability.Closed, ApprovalActionability.WaitingForOthers -> DecisionOutcome.ResolvedElsewhere
            is ApprovalActionability.Open -> when {
                !live.isSameRequestAs(read) -> DecisionOutcome.Changed
                if (approved) open.canApprove else open.canDeny -> null
                else -> DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED, open.approveBlocked)
            }
        }
    }

    private fun hold(read: Approval, outcome: DecisionOutcome) {
        val held = when {
            outcome == DecisionOutcome.PriorOutcomeUnknown -> HeldApprove(commandHash = null)
            outcome is DecisionOutcome.Refused && outcome.reason == DecisionRefusal.NOT_ACCEPTED ->
                HeldApprove(read.commandHash, outcome.approveBlocked)
            else -> return
        }
        mutableHeld.update { it + (read.id to held) }
    }
}

/**
 * Reads with the workspace's scope for an owner or admin. Everyone else, and a manager the server
 * refuses, reads their own requests, which someone else decides.
 */
internal suspend fun <T> readAsManager(session: WorkspaceSession, read: suspend (ApprovalScope) -> T): T {
    if (session.access.value.role.canManageWorkspace) {
        try {
            return read(ApprovalScope.WORKSPACE)
        } catch (e: RelayError.Server) {
            if (e.kind != RelayErrorKind.DENIED) throw e
        }
    }
    return read(ApprovalScope.MINE)
}
