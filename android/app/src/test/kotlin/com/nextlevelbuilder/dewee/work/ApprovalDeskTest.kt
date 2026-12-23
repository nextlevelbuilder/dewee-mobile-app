package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalDecisionBody
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.ApproveBlockedReason
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ApprovalDeskTest {
    private val relay = FakeDecisionInbox().apply {
        decide = { approved -> approval().copy(status = if (approved) ApprovalStatus.APPROVED else ApprovalStatus.DENIED) }
    }
    private val read = approval()

    private fun TestScope.desk(role: String = "owner") = ApprovalDesk(session(workScope(), role), relay) { FIXTURE_NOW }

    private fun ApprovalDesk.outcome() = attempts.value.getValue(read.id).outcome

    private fun off(approval: Approval, held: HeldApprove? = null) =
        approveOff(approval, approval.actionabilityAt(FIXTURE_NOW, canDecide = true) as ApprovalActionability.Open, held)

    @Test
    fun anApproveSendsTheHashOfTheCommandThatWasReadAndNeverConfirmsAnUnknownRun() = runTest {
        val desk = desk()
        assertTrue(desk.approve(read))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.outcome())
        assertEquals(listOf(true to ApprovalDecisionBody(read.commandHash)), relay.approvals.map { it.first to it.second })
        assertNull(relay.approvals.single().second.confirmUnknownOutcome)
    }

    @Test
    fun aDenialNeedsAReasonAndSendsItWithTheHash() = runTest {
        val desk = desk()
        assertFalse(desk.deny(read, "  "))
        assertFalse(desk.deny(read, "x".repeat(1001)))
        assertTrue(desk.deny(read, "Not needed"))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.outcome())
        assertEquals(ApprovalDecisionBody(read.commandHash, "Not needed"), relay.approvals.single().second)
    }

    @Test
    fun nothingIsSentForARequestThatIsNoLongerTheOneThatWasRead() = runTest {
        val live = mapOf(
            read.copy(command = "report export --week 52") to DecisionOutcome.Changed,
            read.copy(commandHash = "sha256:other") to DecisionOutcome.Changed,
            read.copy(workingDirectory = "/") to DecisionOutcome.Changed,
            read.copy(status = ApprovalStatus.DENIED) to DecisionOutcome.ResolvedElsewhere,
            read.copy(status = ApprovalStatus.UNKNOWN) to DecisionOutcome.ResolvedElsewhere,
            read.copy(actionable = false) to DecisionOutcome.ResolvedElsewhere,
            read.copy(expired = true) to DecisionOutcome.Expired,
            read.copy(expiresAtSeconds = FIXTURE_NOW.epochSecond.toDouble()) to DecisionOutcome.Expired,
            read.copy(approveAllowed = false, approveBlockedReason = ApproveBlockedReason.REQUESTER_CANNOT_DECIDE) to
                DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED, ApproveBlockedReason.REQUESTER_CANNOT_DECIDE),
        )
        for ((approval, expected) in live) {
            relay.liveApproval = { approval }
            val desk = desk()
            desk.approve(read)
            advanceUntilIdle()
            assertEquals(expected, desk.outcome())
        }
        assertTrue(relay.approvals.isEmpty())
    }

    @Test
    fun theReReadBeforeADecisionAsksForTheWorkspacesApprovalOnly() = runTest {
        relay.liveApproval = { scope ->
            assertEquals(ApprovalScope.WORKSPACE, scope)
            throw refused(403, "forbidden")
        }
        val desk = desk()
        desk.approve(read)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.ACCESS), desk.outcome())
        assertTrue(relay.approvals.isEmpty())
    }

    @Test
    fun aConflictSaysWhatHappenedAndKeepsTheRequestId() = runTest {
        val expected = mapOf(
            "already_decided" to DecisionOutcome.ResolvedElsewhere,
            "command_changed" to DecisionOutcome.Changed,
            "expired" to DecisionOutcome.Expired,
            "a_reason_from_the_future" to DecisionOutcome.Refused(DecisionRefusal.NOT_ACCEPTED),
        )
        for ((reason, outcome) in expected) {
            relay.decide = { throw conflict("approval_conflict", reason) }
            val desk = desk()
            desk.approve(read)
            advanceUntilIdle()
            assertEquals(outcome, desk.outcome())
            assertEquals("req-409", desk.attempts.value.getValue(read.id).requestId)
        }
    }

    @Test
    fun anApproveWhoseEarlierRunMayHaveActedIsNotOfferedAgainButADenialIs() = runTest {
        relay.decide = { approved ->
            if (approved) throw conflict("approval_conflict", "approval_prior_outcome_unknown")
            approval().copy(status = ApprovalStatus.DENIED)
        }
        val desk = desk()
        desk.approve(read)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.PriorOutcomeUnknown, desk.outcome())
        desk.dismiss(read.id)
        val held = desk.held.value.getValue(read.id)
        assertEquals(ApproveOff.PRIOR_OUTCOME_UNKNOWN, off(read, held))
        assertEquals("whatever the command is now", ApproveOff.PRIOR_OUTCOME_UNKNOWN, off(read.copy(commandHash = "sha256:other"), held))
        assertFalse(desk.approve(read))
        assertTrue(desk.deny(read, "Not needed"))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.outcome())
    }

    @Test
    fun aCommandTheServerTurnedDownIsNotOfferedAgainUntilItChanges() = runTest {
        relay.decide = { throw conflict("approval_conflict", "draft_changed") }
        val desk = desk()
        desk.approve(read)
        advanceUntilIdle()
        val held = desk.held.value.getValue(read.id)
        assertEquals(ApproveOff.DRAFT_CHANGED, off(read, held))
        assertFalse(desk.approve(read))
        assertNull(off(read.copy(commandHash = "sha256:other"), held))
    }

    @Test
    fun aLostAnswerHoldsNothingBackAndARepeatUsesTheSameKey() = runTest {
        relay.decide = { throw lost }
        val desk = desk()
        desk.approve(read)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, desk.outcome())
        assertTrue(desk.held.value.isEmpty())
        desk.dismiss(read.id)
        desk.approve(read)
        advanceUntilIdle()
        assertEquals(1, relay.approvals.map { it.third }.toSet().size)

        // The first try did arrive: the live state says so and nothing is sent again.
        relay.liveApproval = { read.copy(status = ApprovalStatus.APPROVED) }
        desk.approve(read)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.ResolvedElsewhere, desk.outcome())
        assertEquals(2, relay.approvals.size)
    }

    @Test
    fun aWithheldApproveSaysWhy() {
        assertNull(off(read))
        assertEquals(ApproveOff.COMMAND_HIDDEN, off(read.copy(command = " ")))
        assertEquals(
            ApproveOff.REQUESTER_CANNOT_DECIDE,
            off(read.copy(approveAllowed = false, approveBlockedReason = ApproveBlockedReason.REQUESTER_CANNOT_DECIDE)),
        )
        assertEquals(
            "a reason this build does not know grants nothing",
            ApproveOff.NOT_ALLOWED,
            off(read.copy(approveAllowed = false, approveBlockedReason = ApproveBlockedReason.UNKNOWN)),
        )
        val workflow = read.copy(approvalType = Approval.WORKFLOW_NODE, command = "", commandHash = "")
        assertNull("a workflow step has no command to show", off(workflow))
    }

    @Test
    fun aManagerReadsAsOneWhoDecidesAndEveryoneElseReadsTheirOwn() = runTest {
        val scopes = mutableListOf<ApprovalScope>()
        relay.liveApproval = { scope ->
            scopes += scope
            read
        }
        assertTrue(desk("admin").read(read.id).canDecide)
        assertFalse(desk("member").read(read.id).canDecide)
        assertEquals(listOf(ApprovalScope.WORKSPACE, ApprovalScope.MINE), scopes)

        relay.liveApproval = { scope -> if (scope == ApprovalScope.WORKSPACE) throw refused(403, "forbidden") else read }
        assertFalse("a manager the server refuses", desk("owner").read(read.id).canDecide)
        relay.liveApproval = { throw refused(503, "runtime_unavailable") }
        val failure = runCatching { desk("owner").read(read.id) }.exceptionOrNull()
        assertEquals("a failure is not a refusal", 503, (failure as RelayError.Server).status)
    }
}
