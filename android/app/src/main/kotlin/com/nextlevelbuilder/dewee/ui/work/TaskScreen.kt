package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.Fact
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.StopOffer
import com.nextlevelbuilder.dewee.work.stopOffer
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import java.time.Instant

/** One of the member's own tasks: how far it is, its chat and run, and the stop. */
@Composable
fun TaskScreen(features: WorkspaceFeatures, id: String, navigator: ShellNavigator) {
    val detail = rememberLiveRead(features.session, id) { features.relay.task(features.session.workspaceId, id) }
    val now by rememberNow()
    val title = stringResource(R.string.task_title)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack = { navigator.back() })
        LiveReadView(detail, title, stringResource(R.string.tasks_empty_body)) { TaskContent(features, it, now, navigator, detail::refresh) }
    }
}

@Composable
private fun TaskContent(features: WorkspaceFeatures, task: NativeTask, now: Instant, navigator: ShellNavigator, onRefresh: () -> Unit) {
    val desk = features.taskDesk
    val attempts by desk.stopAttempts.collectAsStateWithLifecycle()
    val access by features.session.access.collectAsStateWithLifecycle()
    val attempt = attempts[task.id]
    val offer = stopOffer(task, access.role, access.capabilities)
    var confirming by remember { mutableStateOf(false) }
    val name = task.subject.ifBlank { stringResource(R.string.tasks_untitled) }

    DetailBody {
        Text(name, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(stringResource(taskStateLabel(task.state)), style = MaterialTheme.typography.titleMedium)
        if (attempt != null) {
            DecisionStatus(
                attempt = attempt,
                stillOpen = !task.state.isFinished,
                text = { outcomeText(it, R.string.task_stop_done, elsewhere = R.string.task_stop_finished) },
            ) {
                desk.dismissStop(task.id)
                onRefresh()
            }
        }
        if (task.state.canStop) {
            Fact(R.string.task_step, task.progressStep.orEmpty())
            if (task.progressPercent > 0) Text(stringResource(R.string.tasks_progress, task.progressPercent))
        }
        // Said once the name is known: "an agent" would tell nothing new.
        val agents = rememberAgents(features)
        task.agentKey?.let { knownAgentName(agents, it) }?.let { Text(stringResource(R.string.task_agent, it)) }
        wireInstantOrNull(task.createdAt)?.let { Text(stringResource(R.string.task_started, relativeTime(it, now))) }
        task.completedAt?.let(::wireInstantOrNull)?.let { Text(stringResource(R.string.task_finished, relativeTime(it, now))) }
        TaskLinks(task, navigator)
        if (offer == StopOffer.Offered && attempt == null) {
            OutlinedButton(onClick = { confirming = true }) { Text(stringResource(R.string.task_stop)) }
        }
        stopOffText(offer)?.let { Notice(stringResource(it)) }
        TechnicalDetails(R.string.task_id to task.id, R.string.approval_run_id to task.runId)
    }

    // A task that ended in the meantime has nothing left to confirm.
    if (confirming && offer == StopOffer.Offered) {
        ConfirmDialog(
            title = stringResource(R.string.task_stop_title),
            paragraphs = listOf(stringResource(R.string.task_stop_body, name)),
            confirmLabel = stringResource(R.string.task_stop_button),
            onConfirm = {
                confirming = false
                desk.stop(task)
            },
            dismissLabel = stringResource(R.string.decision_cancel),
            onDismiss = { confirming = false },
        )
    }
}

/** The way to the chat and the run of a task, or why there is none. */
@Composable
private fun TaskLinks(task: NativeTask, navigator: ShellNavigator) {
    val chat = chatOf(task)
    val run = runOf(task)
    if (chat != null) Button(onClick = { navigator.open(chat) }) { Text(stringResource(R.string.task_open_chat)) }
    if (run != null) OutlinedButton(onClick = { navigator.open(run) }) { Text(stringResource(R.string.task_open_run)) }
    val missing = when {
        chat == null && run == null -> R.string.task_not_linked
        run == null -> R.string.task_no_run_link
        chat == null -> R.string.task_no_chat_link
        else -> null
    }
    if (missing != null) Text(stringResource(missing), style = MaterialTheme.typography.bodyMedium)
}
