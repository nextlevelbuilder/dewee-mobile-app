package com.nextlevelbuilder.dewee.ui.work

import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.ApproveBlockedReason
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.InteractionRisk
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.work.ApproveOff
import com.nextlevelbuilder.dewee.work.FIXTURE_NOW
import com.nextlevelbuilder.dewee.work.InboxEntry
import com.nextlevelbuilder.dewee.work.StopOffer
import com.nextlevelbuilder.dewee.work.approval
import com.nextlevelbuilder.dewee.work.case
import com.nextlevelbuilder.dewee.work.runningTask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WorkModelTest {
    private val done = R.string.approval_done_approved

    @Test
    fun onlyAConfirmedDecisionReadsAsDone() {
        assertEquals(done, outcomeText(DecisionOutcome.Resolved, done))
        val others = listOf(
            DecisionOutcome.ResolvedElsewhere, DecisionOutcome.Expired, DecisionOutcome.Changed, DecisionOutcome.PriorOutcomeUnknown,
            DecisionOutcome.NotSent, DecisionOutcome.SignedOut, DecisionOutcome.Unknown,
        ) + DecisionRefusal.entries.map { DecisionOutcome.Refused(it) }
        val texts = others.map { outcomeText(it, done) }
        texts.forEach { assertNotEquals(done, it) }
        assertEquals("each outcome is told apart", texts.size, texts.toSet().size)
    }

    @Test
    fun aRefusalWithAKnownReasonSaysThatReason() {
        fun text(reason: ApproveBlockedReason) = outcomeText(DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED, reason), done)
        assertEquals(R.string.approval_off_requester, text(ApproveBlockedReason.REQUESTER_CANNOT_DECIDE))
        assertEquals(R.string.approval_off_draft_changed, text(ApproveBlockedReason.DRAFT_CHANGED))
        assertEquals(R.string.decision_refused_not_accepted, text(ApproveBlockedReason.UNKNOWN))
        assertEquals(ApproveOff.entries.size, ApproveOff.entries.map(::approveOffText).toSet().size)
    }

    @Test
    fun anOwnerOrAdminIsNeverToldToAskOne() {
        assertEquals(R.string.approval_manager_cannot_decide, notYoursText(canManageWorkspace = true))
        assertEquals(R.string.approval_waiting_others, notYoursText(canManageWorkspace = false))
        val entry = InboxEntry.OfApproval(approval(), canDecide = false)
        assertEquals(R.string.inbox_view_only, queueLabel(entry, canManageWorkspace = true, FIXTURE_NOW))
        assertEquals(R.string.inbox_waiting_for_others, queueLabel(entry, canManageWorkspace = false, FIXTURE_NOW))
    }

    @Test
    fun aQueueRowSaysWhoseTurnItIs() {
        fun label(entry: InboxEntry) = queueLabel(entry, canManageWorkspace = true, FIXTURE_NOW)
        assertEquals(R.string.inbox_waiting_for_you, label(InboxEntry.OfApproval(approval(), canDecide = true)))
        assertEquals(R.string.inbox_waiting_for_you, label(InboxEntry.OfCase(case())))
        assertEquals(R.string.inbox_view_only, label(InboxEntry.OfCase(case().copy(canDecide = false))))
        val choice = case().copy(kind = InteractionKind.CONSULTATION, actionKind = "ui_action.choice")
        assertEquals(R.string.inbox_answer_elsewhere, label(InboxEntry.OfCase(choice)))
    }

    @Test
    fun whatBecameOfACommandIsToldToThePersonWhoAskedOnly() {
        val ran = approval().copy(status = ApprovalStatus.APPROVED, displayState = "completed")
        fun label(state: String, own: Boolean) = approvalStatusLabel(ran.copy(displayState = state), ApprovalActionability.Closed, own)
        assertEquals(R.string.approval_status_completed, label("completed", own = true))
        assertEquals(R.string.approval_status_approved, label("completed", own = false))
        assertEquals(R.string.approval_status_outcome_unknown, label("outcome_unknown", own = true))
        assertEquals("a state this build does not know", R.string.approval_status_approved, label("teleported", own = true))
        assertEquals(
            "past its deadline on this clock, though the server still says pending",
            R.string.approval_status_expired,
            approvalStatusLabel(approval(), ApprovalActionability.Expired, ownRequest = true),
        )
        assertEquals(
            R.string.approval_status_unknown,
            approvalStatusLabel(ran.copy(status = ApprovalStatus.UNKNOWN), ApprovalActionability.Closed, ownRequest = true),
        )
    }

    @Test
    fun anExecutionIsDoneOnlyWhenTheServerSaysSo() {
        assertEquals(R.string.case_execution_completed, executionText("completed"))
        assertEquals(R.string.case_execution_failed, executionText("failed"))
        assertEquals(R.string.case_execution_waiting, executionText(""))
        for (code in listOf("retry_redeemed", "outcome_unknown", "COMPLETED")) assertEquals(R.string.case_execution_unknown, executionText(code))
    }

    @Test
    fun valuesThisBuildDoesNotKnowAreSaidAsUnknown() {
        assertEquals(R.string.case_risk_unknown, riskLabel(InteractionRisk.UNKNOWN))
        assertNull(riskLabel(InteractionRisk.NONE))
        assertNull(approvalRiskLabel(""))
        assertEquals(R.string.approval_risk_external_send, approvalRiskLabel("external_send"))
        assertEquals(R.string.case_risk_unknown, approvalRiskLabel("a_risk_from_the_future"))
        assertEquals(InteractionState.entries.size, InteractionState.entries.map(::caseStateLabel).toSet().size)
        assertEquals(TeamTaskStatus.entries.size, TeamTaskStatus.entries.map(::teamTaskStatusLabel).toSet().size)
    }

    @Test
    fun aSummaryIsReadBesideTheCommandUnlessItOnlyRepeatsIt() {
        val command = "npm publish --access public --tag next"
        fun preview(summary: String) = approvalPreview(approval().copy(command = command, commandSummary = summary))
        assertEquals("Publish the package", preview(" Publish the package "))
        for (repeated in listOf("", "  ", command, "npm publish --access", "npm publish --acc…", "npm publish...", "…")) assertNull(repeated, preview(repeated))
        assertEquals("Publish the package", approvalPreview(approval().copy(command = "", commandSummary = "Publish the package")))
    }

    @Test
    fun aStopThatIsNotOfferedSaysWhyUnlessThereIsNothingToStop() {
        assertNull(stopOffText(StopOffer.Offered))
        assertNull(stopOffText(StopOffer.NothingToStop))
        assertEquals(R.string.task_stop_off_role, stopOffText(StopOffer.RoleCannotStop))
        assertEquals(R.string.task_stop_off_scope, stopOffText(StopOffer.Unavailable(FeatureState.SCOPE_REQUIRED)))
        assertEquals(R.string.task_stop_off_unsupported, stopOffText(StopOffer.Unavailable(FeatureState.UNSUPPORTED)))
    }

    @Test
    fun aLinkIsOfferedOnlyWhenTheServerNamesSomethingThatOpens() {
        val key = approval().sessionKey
        val task = runningTask()
        assertNull(chatOf(task))
        assertNull(runOf(task))
        assertEquals(AppRoute.Chat(key), chatOf(task.copy(sessionKey = key)))
        assertEquals(AppRoute.Run("run_synthetic_0001"), runOf(task.copy(runId = "run_synthetic_0001")))
        assertNull(chatOf(task.copy(sessionKey = "")))
        assertNull(runOf(task.copy(runId = "")))
    }

    @Test
    fun theChatOfAnApprovalOpensForThePersonWhoAskedOnly() {
        val approval = approval()
        assertEquals(AppRoute.Chat(approval.sessionKey), chatOf(approval, approval.requesterUserId))
        assertNull(chatOf(approval, "usr_synthetic_0009"))
        assertNull(chatOf(approval, null))
        assertNull("a request that names nobody is nobody's own", chatOf(approval.copy(requesterUserId = ""), ""))
    }
}
