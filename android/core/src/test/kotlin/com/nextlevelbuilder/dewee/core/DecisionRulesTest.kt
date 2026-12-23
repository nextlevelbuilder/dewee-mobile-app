package com.nextlevelbuilder.dewee.core

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a person may decide at a given time, and what is known after they did. */
class DecisionRulesTest {
    private val approvals = decode(ApprovalList.serializer(), "approvals-ok").approvals
    private val open = approvals[0]
    private val blocked = approvals[1]
    private val workflow = decode(ApprovalList.serializer(), "approvals-workflow-without-hash").approvals.single()
    private val cases = decode(InteractionList.serializer(), "interactions-ok").cases

    /** The fixtures expire at 01:00. */
    private val before = Instant.parse("2026-12-19T00:59:59Z")
    private val deadline = Instant.parse("2026-12-19T01:00:00Z")

    private fun <T> decode(serializer: kotlinx.serialization.KSerializer<T>, name: String): T =
        RelayJson.json.decodeFromString(serializer, ConformanceSuite.read("fixtures/http/$name.json"))

    @Test
    fun approvalIsOpenUntilItsDeadlineAndNotAtIt() {
        assertEquals(ApprovalActionability.Open(canApprove = true, canDeny = true, approveBlocked = null), open.actionabilityAt(before, canDecide = true))
        assertEquals(ApprovalActionability.Expired, open.actionabilityAt(deadline, canDecide = true))
        assertNotNull((open.copy(expiresAtSeconds = 0.0).actionabilityAt(deadline, canDecide = true) as? ApprovalActionability.Open))
    }

    @Test
    fun approvalTheServerClosedIsNeverReopenedByAnEarlyClock() {
        val early = Instant.EPOCH
        assertEquals(ApprovalActionability.Expired, open.copy(expired = true).actionabilityAt(early, canDecide = true))
        assertEquals(ApprovalActionability.Closed, open.copy(actionable = false).actionabilityAt(early, canDecide = true))
        assertEquals(ApprovalActionability.Closed, open.copy(status = ApprovalStatus.UNKNOWN).actionabilityAt(early, canDecide = true))
        assertEquals(ApprovalActionability.Closed, open.copy(status = ApprovalStatus.APPROVED).actionabilityAt(early, canDecide = true))
    }

    @Test
    fun approveNeedsTheServersPermissionAndAReadableCommand() {
        assertEquals(
            ApprovalActionability.Open(canApprove = false, canDeny = true, approveBlocked = ApproveBlockedReason.REQUESTER_CANNOT_DECIDE),
            blocked.actionabilityAt(before, canDecide = true),
        )
        val unreadable = open.copy(command = " ").actionabilityAt(before, canDecide = true) as ApprovalActionability.Open
        assertFalse(unreadable.canApprove)
        val withoutHash = open.copy(commandHash = "").actionabilityAt(before, canDecide = true) as ApprovalActionability.Open
        assertFalse(withoutHash.canApprove || withoutHash.canDeny)
        assertTrue((workflow.actionabilityAt(before, canDecide = true) as ApprovalActionability.Open).canApprove)
        assertEquals(ApprovalActionability.WaitingForOthers, open.actionabilityAt(before, canDecide = false))
    }

    @Test
    fun decisionCarriesTheHashThePersonReadAndADenialItsReason() {
        assertEquals(open.commandHash, ApprovalDecisions.approve(open)?.commandHash)
        assertNull(ApprovalDecisions.approve(open)?.confirmUnknownOutcome)
        assertEquals(true, ApprovalDecisions.approve(open, confirmUnknownOutcome = true)?.confirmUnknownOutcome)
        assertNull(ApprovalDecisions.approve(open.copy(commandHash = "")))
        assertNull(ApprovalDecisions.approve(workflow)?.commandHash)
        assertNull(ApprovalDecisions.deny(open, "  "))
        assertNull(ApprovalDecisions.deny(open, "x".repeat(ApprovalDecisions.REASON_MAX + 1)))
        assertEquals("Chưa đúng tuần", ApprovalDecisions.deny(open, " Chưa đúng tuần ")?.reason)
    }

    @Test
    fun requesterIsAnAgentThenAPersonAndNeverGuessed() {
        assertEquals(ApprovalRequester.Agent(open.agentId), open.requester)
        assertEquals(ApprovalRequester.Person("usr_synthetic_0002"), open.copy(agentId = "").requester)
        assertEquals(ApprovalRequester.Unknown, open.copy(agentId = "", requesterUserId = "").requester)
    }

    @Test
    fun caseWithAWithheldFactCanBeDeniedButNotApproved() {
        val case = cases[0]
        assertEquals(InteractionActions(canDeny = true, canAskMore = true), case.actionsAt(before))
        assertEquals(InteractionActions(), case.actionsAt(deadline))
        assertEquals(InteractionActions(), case.copy(canDecide = false).actionsAt(before))
        assertEquals(InteractionActions(), case.copy(state = InteractionState.UNKNOWN).actionsAt(before))
        assertEquals(InteractionActions(), case.copy(kind = InteractionKind.UNKNOWN).actionsAt(before))
        assertNull(InteractionDecisions.body(case, InteractionDecision.APPROVE))
        assertEquals(case.actionHash, InteractionDecisions.body(case, InteractionDecision.DENY)?.expectedActionHash)
        assertNull(InteractionDecisions.body(cases[1], InteractionDecision.RESPOND, " "))
    }

    @Test
    fun onlyTheServersOwnStateConfirmsADecision() {
        val approved = open.copy(status = ApprovalStatus.APPROVED)
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofApproval(approved = true, answer = approved))
        assertEquals(DecisionOutcome.Unknown, DecisionOutcomes.ofApproval(approved = false, answer = approved))
        assertEquals(DecisionOutcome.Unknown, DecisionOutcomes.ofApproval(approved = true, answer = open))
        val case = cases[0]
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofInteraction(InteractionDecision.APPROVE, case.copy(state = InteractionState.EXECUTING)))
        assertEquals(DecisionOutcome.Unknown, DecisionOutcomes.ofInteraction(InteractionDecision.DENY, case))
    }

    @Test
    fun stopIsConfirmedOnlyByAStoppedTask() {
        val stopped = decode(NativeTaskEnvelope.serializer(), "task-stop-ok").task
        assertEquals(DecisionOutcome.Resolved, DecisionOutcomes.ofStop(stopped))
        assertEquals(DecisionOutcome.ResolvedElsewhere, DecisionOutcomes.ofStop(stopped.copy(displayState = "completed")))
        assertEquals(DecisionOutcome.Unknown, DecisionOutcomes.ofStop(stopped.copy(displayState = "running")))
        assertEquals(DecisionOutcome.Unknown, DecisionOutcomes.ofStop(stopped.copy(displayState = null, status = "paused")))
    }

    @Test
    fun refusalsMapToWhatThePersonShouldBeTold() {
        fun of(status: Int, code: String, reason: String? = null) = DecisionOutcomes.ofRefusal(status, code, reason)
        assertEquals(DecisionOutcome.ResolvedElsewhere, of(409, "approval_conflict", "already_decided"))
        assertEquals(DecisionOutcome.Expired, of(409, "approval_conflict", "expired"))
        assertEquals(DecisionOutcome.Expired, of(409, "approval_expired"))
        assertEquals(DecisionOutcome.Changed, of(409, "approval_conflict", "command_changed"))
        assertEquals(DecisionOutcome.PriorOutcomeUnknown, of(409, "approval_conflict", "approval_prior_outcome_unknown"))
        assertEquals(
            DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED, ApproveBlockedReason.DRAFT_CHANGED),
            of(409, "approval_conflict", "draft_changed"),
        )
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED), of(409, "approval_conflict", "a_new_reason"))
        assertEquals(DecisionOutcome.ResolvedElsewhere, of(409, "interaction_conflict", "already_resolved"))
        assertEquals(DecisionOutcome.Expired, of(409, "interaction_conflict", "case_expired"))
        assertEquals(DecisionOutcome.ResolvedElsewhere, of(409, "action_closed", "state_changed"))
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.ACCESS), of(403, "forbidden"))
        assertEquals(DecisionOutcome.SignedOut, of(401, "token_revoked"))
    }

    @Test
    fun anythingThatMayHaveBeenAppliedStaysUnknown() {
        listOf(
            DecisionOutcomes.ofRefusal(503, "decision_outcome_unknown", null),
            DecisionOutcomes.ofRefusal(503, "runtime_unavailable", null),
            DecisionOutcomes.ofRefusal(502, "http_502", null),
            DecisionOutcomes.ofRefusal(500, "internal_error", null),
            DecisionOutcomes.ofRefusal(409, "conflict", "idempotency_key_reused"),
            DecisionOutcomes.ofRefusal(418, "a_new_code", null),
        ).forEach {
            assertEquals(DecisionOutcome.Unknown, it)
            assertTrue(it.mayHaveBeenApplied)
        }
    }

    @Test
    fun waitingCasesLeaveOutTheOnesTheApprovalsListShows() {
        val mirrored = cases[0].copy(id = "mirror", actionKind = "exec.command")
        val takeover = cases[0].copy(id = "takeover", kind = InteractionKind.TAKEOVER)
        val later = cases[0].copy(id = "later", deadline = "")
        val list = InteractionList(listOf(later, mirrored, takeover, cases[1], cases[1]))
        assertEquals(listOf(cases[1].id, "later"), list.waiting().map { it.id })
    }
}
