package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.InteractionActions
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionDecision
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.InteractionResolveBody
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.workspace.session
import java.time.Instant
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CaseDeskTest {
    private val relay = FakeDecisionInbox()
    private val read = case()
    private val question = read.copy(kind = InteractionKind.CONSULTATION)

    private fun TestScope.desk() = CaseDesk(session(workScope()), relay) { FIXTURE_NOW }

    private fun CaseDesk.outcome() = attempts.value.getValue(read.id).outcome

    @Test
    fun aDecisionCarriesTheHashOfTheActionThatWasRead() = runTest {
        val answers = mapOf(
            InteractionDecision.APPROVE to InteractionState.EXECUTING,
            InteractionDecision.DENY to InteractionState.DENIED,
            InteractionDecision.ASK_MORE to InteractionState.PENDING,
        )
        for ((decision, state) in answers) {
            relay.resolve = { read.copy(state = state) }
            val desk = desk()
            assertTrue(desk.decide(read, decision))
            advanceUntilIdle()
            assertEquals(DecisionOutcome.Resolved, desk.outcome())
            assertEquals(InteractionResolveBody(decision, read.actionHash), relay.resolutions.last().first)
        }
    }

    @Test
    fun anAnswerNeedsTextAndIsSentAsWritten() = runTest {
        relay.liveCase = { question }
        relay.resolve = { question.copy(state = InteractionState.RESPONDED) }
        val desk = desk()
        assertFalse(desk.decide(question, InteractionDecision.RESPOND, " "))
        assertFalse("a question takes no approve", desk.decide(question, InteractionDecision.APPROVE))
        assertTrue(desk.decide(question, InteractionDecision.RESPOND, "Use last week's totals"))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.outcome())
        assertEquals("Use last week's totals", relay.resolutions.single().first.response)
    }

    @Test
    fun anActionWithAFactThatCannotBeShownCanOnlyBeDenied() = runTest {
        val hidden = read.copy(actionFacts = read.actionFacts.map { it.copy(withheld = true) })
        assertEquals(InteractionActions(canDeny = true, canAskMore = true), hidden.offeredAt(FIXTURE_NOW))
        assertFalse(desk().decide(hidden, InteractionDecision.APPROVE))
    }

    @Test
    fun aQuestionWithSetOptionsWaitsForMeButIsAnsweredWhereItWasAsked() = runTest {
        val choice = question.copy(actionKind = "ui_action.choice", canAskMore = false)
        assertTrue(choice.waitsForMe(FIXTURE_NOW))
        assertTrue(choice.mustChooseElsewhere(FIXTURE_NOW))
        assertFalse(desk().decide(choice, InteractionDecision.RESPOND, "Option one"))
        assertFalse("not mine", choice.copy(canDecide = false).waitsForMe(FIXTURE_NOW))
        assertFalse("too late", choice.waitsForMe(Instant.parse("2027-01-01T00:00:00Z")))
        assertFalse("decided", choice.copy(state = InteractionState.RESPONDED).waitsForMe(FIXTURE_NOW))
    }

    @Test
    fun aCaseThatMirrorsACommandApprovalIsNotDecidedTwice() = runTest {
        val mirror = read.copy(actionKind = "exec.command")
        assertEquals(InteractionActions(), mirror.offeredAt(FIXTURE_NOW))
        assertFalse(mirror.waitsForMe(FIXTURE_NOW))
        assertFalse(desk().decide(mirror, InteractionDecision.APPROVE))
    }

    @Test
    fun nothingIsSentForACaseThatIsNoLongerTheOneThatWasRead() = runTest {
        val live: Map<InteractionCase, DecisionOutcome> = mapOf(
            read.copy(actionHash = "sha256:other") to DecisionOutcome.Changed,
            read.copy(actionSummary = "Send it to everyone") to DecisionOutcome.Changed,
            read.copy(actionFacts = emptyList()) to DecisionOutcome.Changed,
            read.copy(state = InteractionState.APPROVED) to DecisionOutcome.ResolvedElsewhere,
            read.copy(state = InteractionState.UNKNOWN) to DecisionOutcome.ResolvedElsewhere,
            read.copy(state = InteractionState.EXPIRED) to DecisionOutcome.Expired,
            read.copy(deadline = "2026-12-19T00:00:00Z") to DecisionOutcome.Expired,
            read.copy(canDecide = false) to DecisionOutcome.Refused(DecisionRefusal.ACCESS),
        )
        for ((case, expected) in live) {
            relay.liveCase = { case }
            val desk = desk()
            desk.decide(read, InteractionDecision.APPROVE)
            advanceUntilIdle()
            assertEquals(expected, desk.outcome())
        }
        assertTrue(relay.resolutions.isEmpty())
    }

    @Test
    fun aConflictOrALostAnswerIsNeverShownAsDone() = runTest {
        val failures = mapOf(
            conflict("interaction_conflict", "already_resolved") to DecisionOutcome.ResolvedElsewhere,
            conflict("interaction_conflict", "case_expired") to DecisionOutcome.Expired,
            conflict("interaction_conflict", "action_hash_mismatch") to DecisionOutcome.Changed,
            lost to DecisionOutcome.Unknown,
        )
        for ((failure, expected) in failures) {
            relay.resolve = { throw failure }
            val desk = desk()
            desk.decide(read, InteractionDecision.DENY)
            advanceUntilIdle()
            assertEquals(expected, desk.outcome())
        }
        relay.resolve = { read }
        val desk = desk()
        desk.decide(read, InteractionDecision.DENY)
        advanceUntilIdle()
        assertEquals("an answer that does not carry the decision", DecisionOutcome.Unknown, desk.outcome())
    }
}
