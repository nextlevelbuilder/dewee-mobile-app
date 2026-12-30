package com.nextlevelbuilder.dewee.ui.work

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import androidx.compose.material3.OutlinedButton
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.RunState
import com.nextlevelbuilder.dewee.core.RunStepState
import com.nextlevelbuilder.dewee.core.RunView
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.titleLines
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** What one run did, step by step, as the server recorded it. */
@Composable
fun RunScreen(session: WorkspaceSession, relay: WorkRelay, runId: String, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val timeline = rememberLiveRead(session, runId) { relay.runTimeline(session.workspaceId, runId) }
    Column(Modifier.fillMaxSize()) {
        DetailHeader(stringResource(R.string.run_title), onBack)
        val emptyTitle = stringResource(R.string.run_empty_title)
        val emptyBody = stringResource(R.string.run_empty_body)
        LiveReadView(timeline, emptyTitle, emptyBody) { value ->
            val run = remember(value) { RunView.of(value.items, value.hasMore) }
            LazyColumn(Modifier.fillMaxSize()) {
                item(key = "state") {
                    Text(
                        text = stringResource(if (run.steps.isEmpty()) R.string.run_empty_body else runStateSentence(run.run)),
                        style = MaterialTheme.typography.bodyLarge,
                        modifier = Modifier.padding(16.dp),
                    )
                }
                // The server names a trace only when this person can read it now.
                value.traceId?.let(MoreRoute::Trace)?.takeIf { it.isValid }?.let { trace ->
                    item(key = "trace") {
                        OutlinedButton(onClick = { onOpen(trace) }, modifier = Modifier.padding(horizontal = 16.dp)) {
                            Text(stringResource(R.string.run_open_trace))
                        }
                    }
                }
                items(run.steps, key = { it.key }) { step ->
                    ListItem(
                        headlineContent = { Text(step.title?.ifBlank { null } ?: stringResource(R.string.run_step_unnamed), maxLines = titleLines(3), overflow = TextOverflow.Ellipsis) },
                        supportingContent = { Text(stringResource(stepStateLabel(step.state))) },
                    )
                    HorizontalDivider()
                }
                if (value.hasMore) item(key = "more") { Footnote(R.string.run_more) }
            }
        }
    }
}

@StringRes
private fun runStateSentence(state: RunState): Int = when (state) {
    RunState.RUNNING -> R.string.run_state_running
    RunState.COMPLETED -> R.string.run_state_completed
    RunState.FAILED -> R.string.run_state_failed
    RunState.CANCELLED -> R.string.run_state_cancelled
    RunState.UNKNOWN -> R.string.run_state_unknown
}

@StringRes
private fun stepStateLabel(state: RunStepState): Int = when (state) {
    RunStepState.DONE -> R.string.run_step_done
    RunStepState.CURRENT -> R.string.run_step_current
    RunStepState.FAILED -> R.string.run_step_failed
    RunStepState.STOPPED -> R.string.run_step_stopped
    RunStepState.UNKNOWN -> R.string.run_step_unknown
}
