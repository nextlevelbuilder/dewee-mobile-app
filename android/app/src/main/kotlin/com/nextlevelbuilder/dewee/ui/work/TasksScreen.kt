package com.nextlevelbuilder.dewee.ui.work

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.NativeTask
import com.nextlevelbuilder.dewee.core.NativeTaskState
import com.nextlevelbuilder.dewee.core.Team
import com.nextlevelbuilder.dewee.core.TeamTask
import com.nextlevelbuilder.dewee.core.TeamTaskFilter
import com.nextlevelbuilder.dewee.core.TeamTaskStatus
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.network.WorkRelay
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.StatusMessage
import com.nextlevelbuilder.dewee.ui.UnavailableMessage
import com.nextlevelbuilder.dewee.ui.chipRowSpacing
import com.nextlevelbuilder.dewee.ui.openRowColors
import com.nextlevelbuilder.dewee.ui.opens
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.ui.titleLines
import com.nextlevelbuilder.dewee.work.TasksStore
import com.nextlevelbuilder.dewee.work.teamWork
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant

/** The member's own agent tasks and, for the people who manage them, the teams' tasks. The root of the Tasks tab. */
@Composable
fun TasksScreen(session: WorkspaceSession, store: TasksStore, relay: WorkRelay, onOpen: (AppRoute) -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    val teams = teamWork(access.role, access.capabilities)
    var showsTeams by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        if (teams != null) {
            Choices(R.string.task_title) {
                FilterChip(!showsTeams, onClick = { showsTeams = false }, label = { Text(stringResource(R.string.tasks_mine)) })
                FilterChip(showsTeams, onClick = { showsTeams = true }, label = { Text(stringResource(R.string.tasks_team)) })
            }
        }
        when {
            teams == null || !showsTeams -> OwnTasks(store, onOpen)
            teams != FeatureState.ON -> UnavailableMessage(teams)
            else -> TeamWork(session, relay, onOpen)
        }
    }
}

@Composable
private fun OwnTasks(store: TasksStore, onOpen: (AppRoute) -> Unit) {
    val now by rememberNow()
    LiveReadView(store.list, stringResource(R.string.tasks_empty_title), stringResource(R.string.tasks_empty_body)) { list ->
        LazyColumn(Modifier.fillMaxSize()) {
            items(list.tasks, key = { it.id }) { TaskRow(it, now, onOpen) }
            if (list.hasMore) item(key = "more") { Footnote(R.string.tasks_more) }
        }
    }
}

@Composable
private fun TaskRow(task: NativeTask, now: Instant, onOpen: (AppRoute) -> Unit) {
    ListItem(
        headlineContent = { Text(task.subject.ifBlank { stringResource(R.string.tasks_untitled) }, maxLines = titleLines(3), overflow = TextOverflow.Ellipsis) },
        overlineContent = { Text(stringResource(taskStateLabel(task.state))) },
        supportingContent = {
            Column {
                if (task.state == NativeTaskState.RUNNING) Progress(task.progressStep, task.progressPercent)
                wireInstantOrNull(task.updatedAt)?.let { Text(stringResource(R.string.tasks_updated, relativeTime(it, now))) }
            }
        },
        colors = openRowColors(AppRoute.Task(task.id)),
        modifier = Modifier.opens(AppRoute.Task(task.id), onOpen = onOpen),
    )
    HorizontalDivider()
}

@Composable
private fun Progress(step: String?, percent: Int) {
    if (!step.isNullOrBlank()) Text(step, maxLines = titleLines(), overflow = TextOverflow.Ellipsis)
    if (percent > 0) Text(stringResource(R.string.tasks_progress, percent))
}

@Composable
private fun TeamWork(session: WorkspaceSession, relay: WorkRelay, onOpen: (AppRoute) -> Unit) {
    val teams = rememberLiveRead(session, "teams") { relay.teams(session.workspaceId).teams }
    val emptyTitle = stringResource(R.string.team_empty_title)
    val emptyBody = stringResource(R.string.team_empty_body)
    LiveReadView(teams, emptyTitle, emptyBody) { all ->
        if (all.isEmpty()) StatusMessage(emptyTitle, emptyBody) else TeamTasks(session, relay, all, onOpen)
    }
}

@Composable
private fun TeamTasks(session: WorkspaceSession, relay: WorkRelay, teams: List<Team>, onOpen: (AppRoute) -> Unit) {
    var chosen by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf(TeamTaskFilter.IN_REVIEW) }
    // A team that is gone falls back to the first one.
    val team = teams.firstOrNull { it.id == chosen } ?: teams.first()
    val now by rememberNow()
    Column(Modifier.fillMaxSize()) {
        if (teams.size > 1) {
            Choices(R.string.team_choose) {
                teams.forEach { FilterChip(it.id == team.id, onClick = { chosen = it.id }, label = { Text(teamName(it)) }) }
            }
        }
        Choices(R.string.team_filter) {
            FILTERS.forEach { FilterChip(it == filter, onClick = { filter = it }, label = { Text(stringResource(teamFilterLabel(it))) }) }
        }
        val tasks = rememberLiveRead(session, team.id to filter) { relay.teamTasks(session.workspaceId, team.id, filter) }
        val emptyTitle = stringResource(R.string.team_tasks_empty_title)
        val emptyBody = stringResource(R.string.team_tasks_empty_body)
        LiveReadView(tasks, emptyTitle, emptyBody) { list ->
            if (list.tasks.isEmpty()) {
                StatusMessage(emptyTitle, emptyBody)
            } else {
                LazyColumn(Modifier.fillMaxSize()) {
                    items(list.tasks, key = { it.id }) { TeamTaskRow(team.id, it, now, onOpen) }
                    if (list.hasMore == true) item(key = "more") { Footnote(R.string.tasks_more) }
                }
            }
        }
    }
}

@Composable
private fun TeamTaskRow(teamId: String, task: TeamTask, now: Instant, onOpen: (AppRoute) -> Unit) {
    ListItem(
        headlineContent = { Text(task.subject.ifBlank { stringResource(R.string.tasks_untitled) }, maxLines = titleLines(3), overflow = TextOverflow.Ellipsis) },
        overlineContent = { Text(listOf(task.identifier, stringResource(teamTaskStatusLabel(task.status))).filter { it.isNotBlank() }.joinToString(" · ")) },
        supportingContent = {
            Column {
                if (task.status == TeamTaskStatus.IN_PROGRESS) Progress(task.progressStep, task.progressPercent)
                wireInstantOrNull(task.updatedAt)?.let { Text(stringResource(R.string.tasks_updated, relativeTime(it, now))) }
            }
        },
        colors = openRowColors(AppRoute.TeamTask(teamId, task.id)),
        modifier = Modifier.opens(AppRoute.TeamTask(teamId, task.id), onOpen = onOpen),
    )
    HorizontalDivider()
}

@Composable
private fun teamName(team: Team): String = team.name.ifBlank { stringResource(R.string.team_untitled) }

/** One choice out of a few, named for TalkBack, wrapping when they do not fit on one line. */
@Composable
private fun Choices(@StringRes label: Int, chips: @Composable () -> Unit) {
    val name = stringResource(label)
    FlowRow(
        modifier = Modifier
            .semantics { contentDescription = name }
            .selectableGroup()
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(chipRowSpacing()),
    ) { chips() }
}

private val FILTERS = listOf(TeamTaskFilter.IN_REVIEW, TeamTaskFilter.ACTIVE, TeamTaskFilter.COMPLETED, TeamTaskFilter.ALL)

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
