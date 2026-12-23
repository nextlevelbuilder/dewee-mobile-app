package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionRefusal
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.workspace.FakeWorkspaceRelay
import com.nextlevelbuilder.dewee.workspace.refused
import com.nextlevelbuilder.dewee.workspace.session
import com.nextlevelbuilder.dewee.workspace.workspace
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private const val TEAM = "00000000-0000-4000-8000-000000000031"

@OptIn(ExperimentalCoroutinesApi::class)
class TaskDeskTest {
    private val relay = FakeWork()
    private val task = runningTask()
    private val review = reviewTask()

    private fun TestScope.desk() = TaskDesk(session(workScope(), "owner"), relay)

    private fun ended(status: String) = task.copy(status = status, displayState = null)

    private fun role(name: String): WorkspaceRole = workspace("ws_a", name).memberRole

    private fun work(group: String, vararg children: Pair<String, String>): WorkspaceCapabilities {
        val nested = children.associate { (name, state) -> name to FeatureStatus(state) }
        return WorkspaceCapabilities(FakeWorkspaceRelay.CONTRACT, mapOf(CapabilityGroup.WORK to FeatureStatus(group, children = nested)))
    }

    @Test
    fun aStopIsOfferedOnlyToAManagerForATaskThatIsGoingOnWhereTheServerTakesIt() {
        val on = work("on", "task_stop" to "on")
        assertEquals(StopOffer.Offered, stopOffer(task, role("owner"), on))
        assertEquals(StopOffer.Offered, stopOffer(task, role("admin"), on))
        assertEquals(StopOffer.RoleCannotStop, stopOffer(task, role("member"), on))
        assertEquals(StopOffer.RoleCannotStop, stopOffer(task, role("a_role_from_the_future"), on))
        assertEquals(StopOffer.NothingToStop, stopOffer(ended("completed"), role("owner"), on))
        assertEquals(StopOffer.NothingToStop, stopOffer(ended("a_status_from_the_future"), role("owner"), on))
        assertEquals(
            StopOffer.Unavailable(FeatureState.SCOPE_REQUIRED),
            stopOffer(task, role("owner"), work("on", "task_stop" to "scope_required")),
        )
        assertEquals(StopOffer.Unavailable(FeatureState.UNSUPPORTED), stopOffer(task, role("owner"), work("on")))
        assertEquals(
            "a part of a group that is off is off",
            StopOffer.Unavailable(FeatureState.OFF),
            stopOffer(task, role("owner"), work("off", "task_stop" to "on")),
        )
    }

    @Test
    fun teamWorkIsShownToManagersOnly() {
        val on = work("on", "teams" to "on")
        assertEquals(FeatureState.ON, teamWork(role("owner"), on))
        assertEquals(FeatureState.ON, teamWork(role("admin"), on))
        assertNull(teamWork(role("member"), on))
        assertNull(teamWork(role("viewer"), on))
        assertEquals(FeatureState.UNSUPPORTED, teamWork(role("owner"), work("on")))
    }

    @Test
    fun aStopIsConfirmedOnlyByAStoppedTask() = runTest {
        val answers = mapOf(
            "cancelled" to DecisionOutcome.Resolved,
            "completed" to DecisionOutcome.ResolvedElsewhere,
            "running" to DecisionOutcome.Unknown,
        )
        for ((status, expected) in answers) {
            relay.stop = { ended(status) }
            val desk = desk()
            assertTrue(desk.stop(task))
            advanceUntilIdle()
            assertEquals(expected, desk.stopAttempts.value.getValue(task.id).outcome)
        }
    }

    @Test
    fun aStopWithoutAnAnswerIsRepeatedWithTheSameKey() = runTest {
        relay.stop = { throw refused(503, "runtime_unavailable") }
        val desk = desk()
        desk.stop(task)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, desk.stopAttempts.value.getValue(task.id).outcome)
        desk.dismissStop(task.id)
        assertTrue(desk.stopAttempts.value.isEmpty())
        relay.stop = { ended("cancelled") }
        desk.stop(task)
        advanceUntilIdle()
        assertEquals(2, relay.stops.size)
        assertEquals(1, relay.stops.toSet().size)
    }

    @Test
    fun aTaskThatIsNotGoingOnIsNeverAskedToStop() = runTest {
        val desk = desk()
        assertFalse(desk.stop(ended("completed")))
        val live: Map<NativeTask, DecisionOutcome> = mapOf(
            ended("completed") to DecisionOutcome.ResolvedElsewhere,
            ended("a_status_from_the_future") to DecisionOutcome.Changed,
        )
        for ((now, expected) in live) {
            relay.task = { now }
            desk.stop(task)
            advanceUntilIdle()
            assertEquals(expected, desk.stopAttempts.value.getValue(task.id).outcome)
        }
        assertTrue(relay.stops.isEmpty())
    }

    @Test
    fun aReviewIsConfirmedByTheTasksNewStatus() = runTest {
        relay.review = { approved -> review.copy(status = if (approved) TeamTaskStatus.COMPLETED else TeamTaskStatus.CANCELLED) }
        val desk = desk()
        assertTrue(desk.approve(TEAM, review))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.reviewAttempts.value.getValue(review.id).outcome)
        desk.dismissReview(review.id)
        assertTrue(desk.reject(TEAM, review, " Totals are wrong "))
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Resolved, desk.reviewAttempts.value.getValue(review.id).outcome)
        assertEquals(listOf(true to null, false to "Totals are wrong"), relay.reviews.map { it.first to it.second })

        relay.review = { review }
        desk.approve(TEAM, review)
        advanceUntilIdle()
        assertEquals(DecisionOutcome.Unknown, desk.reviewAttempts.value.getValue(review.id).outcome)
    }

    @Test
    fun aRejectionMayGoWithoutAReasonButNotWithOneThatIsTooLong() = runTest {
        relay.review = { review.copy(status = TeamTaskStatus.CANCELLED) }
        val desk = desk()
        assertFalse(desk.reject(TEAM, review, "x".repeat(2001)))
        assertTrue(desk.reject(TEAM, review, "  "))
        advanceUntilIdle()
        assertNull(relay.reviews.single().second)
    }

    @Test
    fun aTaskThatLeftReviewOrChangedTakesNoReview() = runTest {
        val desk = desk()
        assertFalse(desk.approve(TEAM, review.copy(status = TeamTaskStatus.IN_PROGRESS)))
        assertFalse(desk.approve(TEAM, review.copy(status = TeamTaskStatus.UNKNOWN)))
        val live = mapOf(
            review.copy(status = TeamTaskStatus.COMPLETED) to DecisionOutcome.ResolvedElsewhere,
            review.copy(result = "Another draft") to DecisionOutcome.Changed,
        )
        for ((now, expected) in live) {
            relay.teamTask = { now }
            desk.approve(TEAM, review)
            advanceUntilIdle()
            assertEquals(expected, desk.reviewAttempts.value.getValue(review.id).outcome)
        }
        assertTrue(relay.reviews.isEmpty())
    }

    @Test
    fun aRefusedReviewSaysSo() = runTest {
        relay.review = { throw refused(403, "forbidden") }
        val desk = desk()
        desk.approve(TEAM, review)
        advanceUntilIdle()
        val attempt = desk.reviewAttempts.value.getValue(review.id)
        assertEquals(DecisionOutcome.Refused(DecisionRefusal.ACCESS), attempt.outcome)
        assertEquals("req-403", attempt.requestId)
    }
}
