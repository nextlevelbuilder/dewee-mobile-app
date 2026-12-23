package com.nextlevelbuilder.dewee.ui.work

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.NativeTaskState
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.TasksStore
import java.time.Instant

/** The member's own agent tasks. The root of the Tasks tab. */
@Composable
fun TasksScreen(store: TasksStore) {
    val now by rememberNow()
    LiveReadView(store.list, stringResource(R.string.tasks_empty_title), stringResource(R.string.tasks_empty_body)) { list ->
        LazyColumn(Modifier.fillMaxSize()) {
            items(list.tasks, key = { it.id }) { TaskRow(it, now) }
            if (list.hasMore) item(key = "more") { Footnote(R.string.tasks_more) }
        }
    }
}

@Composable
private fun TaskRow(task: NativeTask, now: Instant) {
    ListItem(
        headlineContent = { Text(task.subject.ifBlank { stringResource(R.string.tasks_untitled) }, maxLines = 3) },
        overlineContent = { Text(stringResource(taskStateLabel(task.state))) },
        supportingContent = {
            Column {
                if (task.state == NativeTaskState.RUNNING) {
                    task.progressStep?.takeIf { it.isNotBlank() }?.let { Text(it, maxLines = 2) }
                    if (task.progressPercent > 0) Text(stringResource(R.string.tasks_progress, task.progressPercent))
                }
                wireInstantOrNull(task.updatedAt)?.let { Text(stringResource(R.string.tasks_updated, relativeTime(it, now))) }
            }
        },
    )
    HorizontalDivider()
}

@StringRes
internal fun taskStateLabel(state: NativeTaskState): Int = when (state) {
    NativeTaskState.RUNNING -> R.string.task_state_running
    NativeTaskState.NEEDS_HUMAN -> R.string.task_state_needs_human
    NativeTaskState.COMPLETED -> R.string.task_state_completed
    NativeTaskState.FAILED -> R.string.task_state_failed
    NativeTaskState.STOPPED -> R.string.task_state_stopped
    NativeTaskState.OUTCOME_UNKNOWN -> R.string.task_state_outcome_unknown
    NativeTaskState.UNKNOWN -> R.string.task_state_unknown
}
