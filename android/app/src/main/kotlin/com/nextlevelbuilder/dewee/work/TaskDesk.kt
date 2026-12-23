package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.DecisionOutcomes
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.TeamReviews
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.StateFlow

/** The parts of the work group a server switches on by themselves. */
private const val TASK_STOP = "task_stop"
private const val TEAMS = "teams"

/** Whether a stop is offered for a task, and if not, why. */
sealed interface StopOffer {
    data object Offered : StopOffer

    /** The task is not known to be going on, so there is nothing to stop. */
    data object NothingToStop : StopOffer

    /** Only an owner or admin may stop a task, even their own. */
    data object RoleCannotStop : StopOffer

    data class Unavailable(val state: FeatureState) : StopOffer
}

fun stopOffer(task: NativeTask, role: WorkspaceRole, capabilities: WorkspaceCapabilities): StopOffer {
    val state = capabilities.childState(TASK_STOP)
    return when {
        !task.state.canStop -> StopOffer.NothingToStop
        !role.canManageWorkspace -> StopOffer.RoleCannotStop
        state != FeatureState.ON -> StopOffer.Unavailable(state)
        else -> StopOffer.Offered
    }
}

/** Team work is shown to the people who manage it. Null hides it; otherwise the state of the feature. */
fun teamWork(role: WorkspaceRole, capabilities: WorkspaceCapabilities): FeatureState? =
    if (role.canManageWorkspace) capabilities.childState(TEAMS) else null

private fun WorkspaceCapabilities.childState(child: String): FeatureState {
    val group = feature(CapabilityGroup.WORK)
    return if (group.isUsable) group.child(child).state else group.state
}

/** A stop says nothing but "stop", so repeating one always means the same request. */
data object StopTask

data class TeamReview(val approved: Boolean, val reason: String?)

/** Whether both show the same work to the person who reviews it. */
fun TeamTask.isSameWorkAs(other: TeamTask): Boolean =
    id == other.id && subject == other.subject && description == other.description && result == other.result

/** Stops the member's own tasks and reviews team tasks, each after reading the live task again. */
class TaskDesk(private val session: WorkspaceSession, private val relay: WorkRelay) {
    private val stops = Decisions<StopTask>(session)
    private val reviews = Decisions<TeamReview>(session)

    val stopAttempts: StateFlow<Map<String, Attempt<StopTask>>> = stops.attempts
    val reviewAttempts: StateFlow<Map<String, Attempt<TeamReview>>> = reviews.attempts

    /** False when the task is not going on, or a stop is already under way. */
    fun stop(task: NativeTask): Boolean {
        if (!task.state.canStop) return false
        return stops.start(task.id, StopTask, check = { checkStop(task.id) }) { key ->
            DecisionOutcomes.ofStop(relay.stopTask(session.workspaceId, task.id, key))
        }
    }

    private suspend fun checkStop(id: String): DecisionOutcome? {
        val live = relay.task(session.workspaceId, id).state
        return when {
            live.canStop -> null
            live.isFinished -> DecisionOutcome.ResolvedElsewhere
            else -> DecisionOutcome.Changed
        }
    }

    fun approve(teamId: String, read: TeamTask): Boolean = review(teamId, read, TeamReview(approved = true, reason = null))

    /** The reason is optional; one that is given must be readable text of an accepted length. */
    fun reject(teamId: String, read: TeamTask, reason: String): Boolean {
        val text = reason.trim().ifEmpty { null }
        if (text != null && !TeamReviews.isReason(text)) return false
        return review(teamId, read, TeamReview(approved = false, reason = text))
    }

    private fun review(teamId: String, read: TeamTask, review: TeamReview): Boolean {
        if (!read.status.canReview) return false
        return reviews.start(read.id, review, check = { checkReview(teamId, read) }) { key ->
            val answer = if (review.approved) {
                relay.approveTeamTask(session.workspaceId, teamId, read.id, key)
            } else {
                relay.rejectTeamTask(session.workspaceId, teamId, read.id, review.reason, key)
            }
            DecisionOutcomes.ofReview(review.approved, answer)
        }
    }

    private suspend fun checkReview(teamId: String, read: TeamTask): DecisionOutcome? {
        val live = relay.teamTask(session.workspaceId, teamId, read.id)
        return when {
            !live.status.canReview -> DecisionOutcome.ResolvedElsewhere
            !live.isSameWorkAs(read) -> DecisionOutcome.Changed
            else -> null
        }
    }

    fun dismissStop(taskId: String) = stops.dismiss(taskId)

    fun dismissReview(taskId: String) = reviews.dismiss(taskId)
}
