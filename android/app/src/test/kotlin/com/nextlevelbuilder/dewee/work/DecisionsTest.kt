package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.workspace.offline
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class DecisionsTest {
    private val keys = mutableListOf<IdempotencyKey>()

    private fun answering(outcome: () -> DecisionOutcome): suspend (IdempotencyKey) -> DecisionOutcome = { key ->
        keys += key
        outcome()
    }

    @Test
    fun aSecondTapWhileTheFirstIsUnderWaySendsNothing() = runTest {
        val decisions = Decisions<String>(session(workScope()))
        val gate = CompletableDeferred<Unit>()
        val send: suspend (IdempotencyKey) -> DecisionOutcome = { key ->
            keys += key
            gate.await()
            DecisionOutcome.Resolved
        }
        assertTrue(decisions.start("a", "approve", { null }, send))
        assertFalse("before the re-read", decisions.start("a", "approve", { null }, send))
        advanceUntilIdle()
        assertFalse("while it is sent", decisions.start("a", "deny", { null }, send))
        decisions.dismiss("a")
        assertNull("still shown as under way", decisions.attempts.value.getValue("a").outcome)
        assertTrue("another item is free", decisions.start("b", "approve", { null }, send))
        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(2, keys.size)
        assertEquals(DecisionOutcome.Resolved, decisions.attempts.value.getValue("a").outcome)
    }

    @Test
    fun anUnknownOutcomeIsRepeatedWithTheSameKeyAndNeverByItself() = runTest {
        val decisions = Decisions<String>(session(workScope()))
        decisions.start("a", "approve", { null }, answering { throw lost })
        advanceUntilIdle()
        assertEquals(Attempt("approve", DecisionOutcome.Unknown, "req-lost"), decisions.attempts.value["a"])
        assertEquals(1, keys.size)

        // A repeat that never left the phone settles nothing about the first one.
        decisions.start("a", "approve", { null }, answering { throw offline })
        advanceUntilIdle()
        assertEquals(DecisionOutcome.NotSent, decisions.attempts.value.getValue("a").outcome)

        decisions.dismiss("a")
        decisions.start("a", "approve", { null }, answering { DecisionOutcome.Resolved })
        advanceUntilIdle()
        assertEquals(1, keys.toSet().size)

        decisions.start("a", "approve", { null }, answering { DecisionOutcome.Resolved })
        advanceUntilIdle()
        assertNotEquals("a settled decision's key is spent", keys[0], keys.last())
    }

    @Test
    fun aDifferentDecisionNeverCarriesTheKeyOfTheUnknownOne() = runTest {
        val decisions = Decisions<String>(session(workScope()))
        decisions.start("a", "approve", { null }, answering { throw lost })
        advanceUntilIdle()
        decisions.start("a", "deny", { null }, answering { DecisionOutcome.Resolved })
        advanceUntilIdle()
        assertEquals(2, keys.toSet().size)
    }

    @Test
    fun nothingIsSentWhenTheLiveStateSaysOtherwiseOrCannotBeRead() = runTest {
        val decisions = Decisions<String>(session(workScope()))
        val send = answering { throw AssertionError("sent") }
        decisions.start("a", "approve", { DecisionOutcome.Changed }, send)
        decisions.start("b", "approve", { throw lost }, send)
        decisions.start("c", "approve", { throw refused(403, "membership_suspended") }, send)
        decisions.start("d", "approve", { throw refused(401, "unauthorized") }, send)
        advanceUntilIdle()
        val shown = decisions.attempts.value
        assertEquals(DecisionOutcome.Changed, shown.getValue("a").outcome)
        assertEquals("a read that failed says nothing was sent", Attempt("approve", DecisionOutcome.NotSent, "req-lost"), shown["b"])
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.MEMBERSHIP), shown.getValue("c").outcome)
        assertEquals(DecisionOutcome.SignedOut, shown.getValue("d").outcome)
        assertTrue(keys.isEmpty())
    }

    @Test
    fun aWriteUnderWayFinishesWhenTheWorkspaceIsSwitchedAndItsResultGoesNowhere() = runTest {
        val session = session(workScope())
        val decisions = Decisions<String>(session)
        val gate = CompletableDeferred<Unit>()
        var finished = false
        decisions.start("a", "approve", { null }) {
            gate.await()
            finished = true
            DecisionOutcome.Resolved
        }
        advanceUntilIdle()
        session.close()
        advanceUntilIdle()
        assertFalse(finished)
        gate.complete(Unit)
        advanceUntilIdle()
        assertTrue(finished)
        assertNull(decisions.attempts.value.getValue("a").outcome)
    }

    @Test
    fun aDecisionNotYetSentIsDroppedWhenTheWorkspaceClosesOrThePersonSignsOut() = runTest {
        for (signOut in listOf(false, true)) {
            val account = workScope()
            val session = session(account)
            val gate = CompletableDeferred<DecisionOutcome?>()
            Decisions<String>(session).start("a", "approve", { gate.await() }, answering { DecisionOutcome.Resolved })
            advanceUntilIdle()
            if (signOut) account.cancel() else session.close()
            gate.complete(null)
            advanceUntilIdle()
            assertTrue(keys.isEmpty())
        }
    }

    @Test
    fun everyOutcomeAsksTheListsToReadAgain() = runTest {
        val session = session(workScope())
        var refreshes = 0
        session.onRefresh { refreshes += 1 }
        advanceUntilIdle()
        val decisions = Decisions<String>(session)
        decisions.start("a", "approve", { null }, answering { DecisionOutcome.Resolved })
        advanceUntilIdle()
        assertEquals(1, refreshes)
        decisions.start("b", "approve", { DecisionOutcome.ResolvedElsewhere }, answering { DecisionOutcome.Resolved })
        advanceUntilIdle()
        assertEquals(2, refreshes)
        decisions.start("c", "approve", { null }, answering { throw lost })
        advanceUntilIdle()
        assertEquals(3, refreshes)
    }
}
