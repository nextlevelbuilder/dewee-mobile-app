package com.nextlevelbuilder.dewee.ui.work

import androidx.annotation.StringRes
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalFollowUp
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.ApproveBlockedReason
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.InteractionDecision
import com.nextlevelbuilder.dewee.core.InteractionRisk
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.TeamTaskFilter
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.work.ApproveOff
import com.nextlevelbuilder.dewee.work.InboxEntry
import com.nextlevelbuilder.dewee.work.StopOffer
import com.nextlevelbuilder.dewee.work.mustChooseElsewhere
import java.time.Instant

/** What the server's answer to a decision means, in one sentence. Never a server code. */
@StringRes
fun outcomeText(
    outcome: DecisionOutcome,
    @StringRes resolved: Int,
    @StringRes elsewhere: Int = R.string.decision_elsewhere,
): Int = when (outcome) {
    DecisionOutcome.Resolved -> resolved
    DecisionOutcome.ResolvedElsewhere -> elsewhere
    DecisionOutcome.Expired -> R.string.decision_expired
    DecisionOutcome.Changed -> R.string.decision_changed
    DecisionOutcome.PriorOutcomeUnknown -> R.string.approval_off_prior_unknown
    is DecisionOutcome.Refused -> when (outcome.approveBlocked) {
        ApproveBlockedReason.REQUESTER_CANNOT_DECIDE -> R.string.approval_off_requester
        ApproveBlockedReason.DRAFT_CHANGED -> R.string.approval_off_draft_changed
        ApproveBlockedReason.OPTIMIZER_DRAFT -> R.string.approval_off_optimizer
        ApproveBlockedReason.INVALID_SCOPE -> R.string.approval_off_scope
        ApproveBlockedReason.UNKNOWN, null -> when (outcome.reason) {
            DecisionRefusal.ACCESS -> R.string.decision_refused_access
            DecisionRefusal.MEMBERSHIP -> R.string.decision_refused_membership
            DecisionRefusal.INVALID -> R.string.decision_refused_invalid
            DecisionRefusal.UNSUPPORTED -> R.string.decision_refused_unsupported
            DecisionRefusal.NOT_ACCEPTED -> R.string.decision_refused_not_accepted
        }
    }
    DecisionOutcome.NotSent -> R.string.decision_not_sent
    DecisionOutcome.SignedOut -> R.string.decision_signed_out
    DecisionOutcome.Unknown -> R.string.decision_unknown
}

@StringRes
fun approveOffText(off: ApproveOff): Int = when (off) {
    ApproveOff.PRIOR_OUTCOME_UNKNOWN -> R.string.approval_off_prior_unknown
    ApproveOff.NOT_ACCEPTED -> R.string.approval_off_not_accepted
    ApproveOff.COMMAND_HIDDEN -> R.string.approval_command_hidden
    ApproveOff.REQUESTER_CANNOT_DECIDE -> R.string.approval_off_requester
    ApproveOff.DRAFT_CHANGED -> R.string.approval_off_draft_changed
    ApproveOff.OPTIMIZER_DRAFT -> R.string.approval_off_optimizer
    ApproveOff.INVALID_SCOPE -> R.string.approval_off_scope
    ApproveOff.NOT_ALLOWED -> R.string.approval_off_not_allowed
}

/**
 * Where an approval stands. [ownRequest] adds what became of the command, which only the person
 * who asked is told.
 */
@StringRes
fun approvalStatusLabel(approval: Approval, actionability: ApprovalActionability, ownRequest: Boolean): Int = when (approval.status) {
    ApprovalStatus.APPROVED -> when (approval.followUp.takeIf { ownRequest }) {
        ApprovalFollowUp.RUNNING -> R.string.approval_status_running
        ApprovalFollowUp.COMPLETED -> R.string.approval_status_completed
        ApprovalFollowUp.FAILED -> R.string.approval_status_failed
        ApprovalFollowUp.OUTCOME_UNKNOWN -> R.string.approval_status_outcome_unknown
        null -> R.string.approval_status_approved
    }
    ApprovalStatus.DENIED -> R.string.approval_status_denied
    ApprovalStatus.EXPIRED -> R.string.approval_status_expired
    ApprovalStatus.UNKNOWN -> R.string.approval_status_unknown
    ApprovalStatus.PENDING -> when (actionability) {
        ApprovalActionability.Expired -> R.string.approval_status_expired
        ApprovalActionability.Closed -> R.string.approval_status_closed
        is ApprovalActionability.Open, ApprovalActionability.WaitingForOthers -> R.string.approval_status_waiting
    }
}

/**
 * Why an open approval cannot be decided by this person at all. An owner or admin is never told to
 * ask one: they may be the only one there is.
 */
@StringRes
fun notYoursText(canManageWorkspace: Boolean): Int =
    if (canManageWorkspace) R.string.approval_manager_cannot_decide else R.string.approval_waiting_others

/** Whose turn an item of the queue is. */
@StringRes
fun queueLabel(entry: InboxEntry, canManageWorkspace: Boolean, now: Instant): Int = when {
    entry is InboxEntry.OfCase && entry.case.mustChooseElsewhere(now) -> R.string.inbox_answer_elsewhere
    entry.waitsForMe(now) -> R.string.inbox_waiting_for_you
    entry is InboxEntry.OfApproval && !entry.canDecide && !canManageWorkspace -> R.string.inbox_waiting_for_others
    else -> R.string.inbox_view_only
}

@StringRes
fun caseStateLabel(state: InteractionState): Int = when (state) {
    InteractionState.PENDING -> R.string.case_state_pending
    InteractionState.APPROVED -> R.string.case_state_approved
    InteractionState.DENIED -> R.string.case_state_denied
    InteractionState.RESPONDED -> R.string.case_state_responded
    InteractionState.EXPIRED -> R.string.case_state_expired
    InteractionState.CANCELLED -> R.string.case_state_cancelled
    InteractionState.REVOKED -> R.string.case_state_revoked
    InteractionState.EXECUTING -> R.string.case_state_executing
    InteractionState.COMPLETED -> R.string.case_state_completed
    InteractionState.FAILED -> R.string.case_state_failed
    InteractionState.UNKNOWN -> R.string.case_state_unknown
}

/**
 * What an approval is about in the server's words, to read before the exact command. Null when they
 * only repeat the command, also where they are cut short.
 */
fun approvalPreview(approval: Approval): String? = approval.commandSummary.trim().takeIf { preview ->
    val start = preview.removeSuffix("…").removeSuffix("...").trim()
    start.isNotEmpty() && !approval.command.trim().startsWith(start)
}

/** The kind of risk the server names on an approval. One this build does not know is said, never read as low. */
@StringRes
fun approvalRiskLabel(riskClass: String): Int? = when (riskClass) {
    "" -> null
    "external_send" -> R.string.approval_risk_external_send
    else -> R.string.case_risk_unknown
}

/** Null when the server names no risk. One this build does not know is said, never read as low. */
@StringRes
fun riskLabel(risk: InteractionRisk): Int? = when (risk) {
    InteractionRisk.LOW -> R.string.case_risk_low
    InteractionRisk.MEDIUM -> R.string.case_risk_medium
    InteractionRisk.HIGH -> R.string.case_risk_high
    InteractionRisk.CRITICAL -> R.string.case_risk_critical
    InteractionRisk.NONE -> null
    InteractionRisk.UNKNOWN -> R.string.case_risk_unknown
}

/** Whether an approved command ran. A code this build does not know confirms nothing. */
@StringRes
fun executionText(outcome: String): Int = when (outcome) {
    "" -> R.string.case_execution_waiting
    "completed" -> R.string.case_execution_completed
    "failed" -> R.string.case_execution_failed
    else -> R.string.case_execution_unknown
}

@StringRes
fun caseDoneText(decision: InteractionDecision): Int = when (decision) {
    InteractionDecision.APPROVE -> R.string.case_done_approve
    InteractionDecision.DENY -> R.string.case_done_deny
    InteractionDecision.RESPOND -> R.string.case_done_respond
    InteractionDecision.ASK_MORE -> R.string.case_done_more
}

/** Why a stop is not offered; null when it is, and when there is nothing to stop. */
@StringRes
fun stopOffText(offer: StopOffer): Int? = when (offer) {
    StopOffer.Offered, StopOffer.NothingToStop -> null
    StopOffer.RoleCannotStop -> R.string.task_stop_off_role
    is StopOffer.Unavailable -> when (offer.state) {
        FeatureState.SCOPE_REQUIRED -> R.string.task_stop_off_scope
        FeatureState.FORBIDDEN -> R.string.task_stop_off_role
        FeatureState.OFF, FeatureState.UNSUPPORTED, FeatureState.ON -> R.string.task_stop_off_unsupported
    }
}

@StringRes
fun teamTaskStatusLabel(status: TeamTaskStatus): Int = when (status) {
    TeamTaskStatus.PENDING -> R.string.team_status_pending
    TeamTaskStatus.IN_PROGRESS -> R.string.team_status_in_progress
    TeamTaskStatus.COMPLETED -> R.string.team_status_completed
    TeamTaskStatus.BLOCKED -> R.string.team_status_blocked
    TeamTaskStatus.FAILED -> R.string.team_status_failed
    TeamTaskStatus.IN_REVIEW -> R.string.team_status_in_review
    TeamTaskStatus.CANCELLED -> R.string.team_status_cancelled
    TeamTaskStatus.STALE -> R.string.team_status_stale
    TeamTaskStatus.UNKNOWN -> R.string.team_status_unknown
}

@StringRes
fun teamFilterLabel(filter: TeamTaskFilter): Int = when (filter) {
    TeamTaskFilter.IN_REVIEW -> R.string.team_filter_review
    TeamTaskFilter.ACTIVE -> R.string.team_filter_active
    TeamTaskFilter.COMPLETED -> R.string.team_filter_completed
    TeamTaskFilter.ALL -> R.string.team_filter_all
}

/** The chat a task was started from, when the server names one this app can open. */
fun chatOf(task: NativeTask): AppRoute.Chat? = task.sessionKey?.let(AppRoute::Chat)?.takeIf { it.isValid }

fun runOf(task: NativeTask): AppRoute.Run? = task.runId?.let(AppRoute::Run)?.takeIf { it.isValid }

/** The chat an approval came from, for the person who asked: nobody can open another member's chat. */
fun chatOf(approval: Approval, userId: String?): AppRoute.Chat? =
    AppRoute.Chat(approval.sessionKey).takeIf { it.isValid && isOwnRequest(approval, userId) }

fun isOwnRequest(approval: Approval, userId: String?): Boolean =
    !userId.isNullOrEmpty() && approval.requesterUserId == userId
