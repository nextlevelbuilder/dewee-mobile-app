package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.SecureScreen
import com.nextlevelbuilder.dewee.ui.StatusMessage
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.ui.titleLines
import com.nextlevelbuilder.dewee.work.InboxEntry
import com.nextlevelbuilder.dewee.work.InboxStore
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant

/** Everything that waits for a decision, as one queue. The root of the Inbox tab. */
@Composable
fun InboxScreen(session: WorkspaceSession, store: InboxStore, onOpen: (AppRoute) -> Unit) {
    // Approvals quote what an agent wants to run.
    SecureScreen()
    val now by rememberNow()
    val access by session.access.collectAsStateWithLifecycle()
    val state by store.items.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.items.ensureLoaded() }
    val emptyTitle = stringResource(R.string.inbox_empty_title)
    val emptyBody = stringResource(R.string.inbox_empty_body)
    Column(Modifier.fillMaxSize()) {
        // Reachable from an empty inbox too: that is where one looks for what became of a request.
        if (state is LoadState.Empty || state is LoadState.Content) {
            TextButton(onClick = { onOpen(AppRoute.DecidedApprovals) }, modifier = Modifier.padding(horizontal = 8.dp)) {
                Text(stringResource(R.string.inbox_decided_open))
            }
        }
        LoadStateView(state, emptyTitle, emptyBody, onRetry = store.items::refresh) { items ->
            val queue = items.queue(now)
            Column(Modifier.fillMaxSize()) {
                items.approvalsProblem?.let { MissingHalf(R.string.inbox_approvals_missing, it, store.items::refresh) }
                items.casesProblem?.let { MissingHalf(R.string.inbox_questions_missing, it, store.items::refresh) }
                // A list whose every item passed its deadline is empty too, but a missing half is not "nothing".
                if (queue.isEmpty()) {
                    if (items.approvalsProblem == null && items.casesProblem == null) StatusMessage(emptyTitle, emptyBody)
                    return@Column
                }
                LazyColumn(Modifier.fillMaxSize()) {
                    items(queue, key = { it.key }) { InboxRow(it, access.role.canManageWorkspace, now, onOpen) }
                    if (items.hasMore) item(key = "more") { Footnote(R.string.inbox_more) }
                }
            }
        }
    }
}

/** The member's own requests that were decided or ran out of time. */
@Composable
fun DecidedApprovalsScreen(store: InboxStore, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    SecureScreen()
    val now by rememberNow()
    val title = stringResource(R.string.inbox_decided_open)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack)
        LiveReadView(store.decided, title, stringResource(R.string.inbox_decided_empty)) { approvals ->
            LazyColumn(Modifier.fillMaxSize()) {
                item(key = "note") { Footnote(R.string.inbox_decided_note) }
                items(approvals, key = { it.id }) { approval ->
                    val label = approvalStatusLabel(approval, approval.actionabilityAt(now, canDecide = false), ownRequest = true)
                    ListItem(
                        headlineContent = { Text(approval.summary, maxLines = titleLines(3), overflow = TextOverflow.Ellipsis) },
                        overlineContent = { Text(stringResource(label)) },
                        supportingContent = approval.resolvedAt?.let { at ->
                            { Text(stringResource(R.string.approval_decided_at, relativeTime(at, now))) }
                        },
                        modifier = Modifier.opens(AppRoute.Approval(approval.id), onOpen),
                    )
                    HorizontalDivider()
                }
            }
        }
    }
}

/** A row that opens [route]; one the app could not address stays readable but is no button. */
internal fun Modifier.opens(route: AppRoute, onOpen: (AppRoute) -> Unit): Modifier =
    if (route.isValid) clickable(role = Role.Button) { onOpen(route) } else this

@Composable
private fun MissingHalf(message: Int, problem: Problem, onRetry: () -> Unit) {
    FailureBanner(
        message = stringResource(message, stringResource(problemBody(problem))),
        requestId = problem.requestId,
        actionLabel = stringResource(R.string.action_retry),
        onAction = onRetry,
    )
}

@Composable
private fun InboxRow(entry: InboxEntry, canManageWorkspace: Boolean, now: Instant, onOpen: (AppRoute) -> Unit) {
    val title: String
    val kind: Int
    var agent = ""
    when (entry) {
        is InboxEntry.OfApproval -> {
            kind = R.string.inbox_approval
            title = entry.approval.summary
        }
        is InboxEntry.OfCase -> {
            kind = if (entry.case.kind == InteractionKind.APPROVAL) R.string.inbox_approval else R.string.inbox_question
            title = entry.case.actionSummary
            agent = entry.case.agentName.ifBlank { entry.case.agentKey }
        }
    }
    ListItem(
        headlineContent = { Text(title.ifBlank { stringResource(kind) }, maxLines = titleLines(3), overflow = TextOverflow.Ellipsis) },
        overlineContent = { Text("${stringResource(kind)} · ${stringResource(queueLabel(entry, canManageWorkspace, now))}") },
        supportingContent = {
            Column {
                if (agent.isNotBlank()) Text(stringResource(R.string.inbox_from_agent, agent))
                entry.deadline?.let { Text(stringResource(R.string.inbox_deadline, relativeTime(it, now))) }
            }
        },
        modifier = Modifier.opens(entry.route, onOpen),
    )
    HorizontalDivider()
}

@Composable
internal fun SectionHeading(label: Int) {
    Text(
        text = stringResource(label),
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp).semantics { heading() },
    )
}

@Composable
internal fun Footnote(label: Int) {
    Text(
        text = stringResource(label),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(16.dp),
    )
}
