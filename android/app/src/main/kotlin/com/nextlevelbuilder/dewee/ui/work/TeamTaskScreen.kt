package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.TeamReviews
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.Fact
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.UnavailableMessage
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.isSameWorkAs
import com.nextlevelbuilder.dewee.work.teamWork
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import java.time.Instant

/** One task of a team, its result, and the review for the people who manage the workspace. */
@Composable
fun TeamTaskScreen(features: WorkspaceFeatures, teamId: String, id: String, onBack: () -> Unit) {
    val access by features.session.access.collectAsStateWithLifecycle()
    val teams = teamWork(access.role, access.capabilities)
    val title = stringResource(R.string.team_task_title)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack)
        // The role may have changed since this screen was opened.
        if (teams != FeatureState.ON) {
            UnavailableMessage(teams ?: FeatureState.FORBIDDEN)
            return@Column
        }
        val detail = rememberLiveRead(features.session, id) { features.relay.teamTask(features.session.workspaceId, teamId, id) }
        val now by rememberNow()
        LiveReadView(detail, title, stringResource(R.string.team_tasks_empty_body)) { task ->
            TeamTaskContent(features, teamId, task, now, detail::refresh)
        }
    }
}

/** What the person is asked to confirm, with the task exactly as it was on screen. */
private class ReviewConfirm(val read: TeamTask, val approve: Boolean)

@Composable
private fun TeamTaskContent(features: WorkspaceFeatures, teamId: String, task: TeamTask, now: Instant, onRefresh: () -> Unit) {
    val desk = features.taskDesk
    val attempts by desk.reviewAttempts.collectAsStateWithLifecycle()
    val attempt = attempts[task.id]
    var confirming by remember { mutableStateOf<ReviewConfirm?>(null) }
    var changed by remember { mutableStateOf(false) }
    val confirmed = confirming
    val stillAsRead = confirmed != null && task.status.canReview && confirmed.read.isSameWorkAs(task)
    LaunchedEffect(confirmed, stillAsRead) {
        if (confirmed != null && !stillAsRead) {
            confirming = null
            changed = true
        }
    }
    val name = task.subject.ifBlank { stringResource(R.string.tasks_untitled) }

    DetailBody {
        Text(name, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(stringResource(teamTaskStatusLabel(task.status)), style = MaterialTheme.typography.titleMedium)
        if (attempt != null) {
            val done = if (attempt.decision.approved) R.string.team_done_approved else R.string.team_done_rejected
            DecisionStatus(
                attempt = attempt,
                stillOpen = task.status.canReview,
                text = { outcomeText(it, done, elsewhere = R.string.team_review_closed) },
            ) {
                desk.dismissReview(task.id)
                onRefresh()
            }
        }
        if (changed) Notice(stringResource(R.string.decision_changed))
        val agents = rememberAgents(features)
        task.ownerAgentKey?.let { knownAgentName(agents, it) }?.let { Text(stringResource(R.string.task_agent, it)) }
        if (task.status == TeamTaskStatus.IN_PROGRESS) Fact(R.string.task_step, task.progressStep.orEmpty())
        SelectionContainer { Fact(R.string.team_task_description, task.description.orEmpty()) }
        if (!task.result.isNullOrBlank()) {
            SelectionContainer { Fact(R.string.team_task_result, task.result.orEmpty()) }
        } else if (task.status.canReview) {
            Notice(stringResource(R.string.team_task_no_result))
        }
        wireInstantOrNull(task.updatedAt)?.let { Text(stringResource(R.string.tasks_updated, relativeTime(it, now))) }
        if (task.status.canReview && attempt == null) {
            DecisionButtons(
                approve = R.string.team_approve,
                onApprove = { changed = false; confirming = ReviewConfirm(task, approve = true) },
                deny = R.string.team_reject,
                onDeny = { changed = false; confirming = ReviewConfirm(task, approve = false) },
            )
        }
        TechnicalDetails(R.string.task_id to task.id)
    }

    if (confirmed != null && stillAsRead) {
        ConfirmReview(confirmed, name, onCancel = { confirming = null }) { reason ->
            confirming = null
            if (confirmed.approve) desk.approve(teamId, confirmed.read) else desk.reject(teamId, confirmed.read, reason)
        }
    }
}

@Composable
private fun ConfirmReview(confirm: ReviewConfirm, name: String, onCancel: () -> Unit, onDecide: (reason: String) -> Unit) {
    if (confirm.approve) {
        ConfirmDialog(
            title = stringResource(R.string.team_approve_title),
            paragraphs = listOf(stringResource(R.string.team_approve_body, name)),
            confirmLabel = stringResource(R.string.team_approve_button),
            onConfirm = { onDecide("") },
            dismissLabel = stringResource(R.string.decision_cancel),
            onDismiss = onCancel,
            isDestructive = false,
        )
        return
    }
    var reason by rememberSaveable(confirm.read.id) { mutableStateOf("") }
    ConfirmDialog(
        title = stringResource(R.string.team_reject_title),
        paragraphs = listOf(stringResource(R.string.team_reject_body, name)),
        confirmLabel = stringResource(R.string.team_reject_button),
        onConfirm = { onDecide(reason) },
        dismissLabel = stringResource(R.string.decision_cancel),
        onDismiss = onCancel,
        canConfirm = reason.isBlank() || TeamReviews.isReason(reason.trim()),
    ) {
        DecisionTextField(reason, { reason = it }, label = stringResource(R.string.team_reject_reason), max = TeamReviews.REASON_MAX)
    }
}
