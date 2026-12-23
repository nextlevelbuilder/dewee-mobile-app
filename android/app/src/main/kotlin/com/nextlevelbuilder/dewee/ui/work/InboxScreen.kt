package com.nextlevelbuilder.dewee.ui.work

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
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.InteractionActions
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.core.actionsAt
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.SecureScreen
import com.nextlevelbuilder.dewee.ui.StatusMessage
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.InboxStore
import com.nextlevelbuilder.dewee.workspace.Problem
import java.time.Instant

/** What waits for a decision: approvals, then questions from agents. The root of the Inbox tab. */
@Composable
fun InboxScreen(store: InboxStore) {
    // Approvals quote what an agent wants to run.
    SecureScreen()
    val now by rememberNow()
    val emptyTitle = stringResource(R.string.inbox_empty_title)
    val emptyBody = stringResource(R.string.inbox_empty_body)
    LiveReadView(store.items, emptyTitle, emptyBody) { items ->
        val approvals = items.openApprovals(now)
        val cases = items.openCases(now)
        Column(Modifier.fillMaxSize()) {
            items.approvalsProblem?.let { MissingHalf(R.string.inbox_approvals_missing, it, store.items::refresh) }
            items.casesProblem?.let { MissingHalf(R.string.inbox_questions_missing, it, store.items::refresh) }
            // A list whose every item passed its deadline is empty too, but a missing half is not "nothing".
            if (approvals.isEmpty() && cases.isEmpty()) {
                if (items.approvalsProblem == null && items.casesProblem == null) StatusMessage(emptyTitle, emptyBody)
                return@Column
            }
            LazyColumn(Modifier.fillMaxSize()) {
                if (approvals.isNotEmpty()) {
                    item(key = "approvals") { SectionHeading(R.string.inbox_section_approvals) }
                    items(approvals, key = { "approval:${it.id}" }) { ApprovalRow(it, items.canDecideApprovals, now) }
                }
                if (cases.isNotEmpty()) {
                    item(key = "questions") { SectionHeading(R.string.inbox_section_questions) }
                    items(cases, key = { "case:${it.id}" }) { CaseRow(it, now) }
                }
                if (items.hasMore) item(key = "more") { Footnote(R.string.inbox_more) }
            }
        }
    }
}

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
private fun ApprovalRow(approval: Approval, canDecide: Boolean, now: Instant) {
    val open = approval.actionabilityAt(now, canDecide) as? ApprovalActionability.Open
    val whose = when {
        open == null -> R.string.inbox_waiting_for_others
        open.canApprove || open.canDeny -> R.string.inbox_waiting_for_you
        else -> R.string.inbox_view_only
    }
    ListItem(
        headlineContent = { Text(approval.summary, maxLines = 3) },
        overlineContent = { Text(stringResource(whose)) },
        supportingContent = approval.expiresAt?.let { at -> { Text(stringResource(R.string.inbox_deadline, relativeTime(at, now))) } },
    )
    HorizontalDivider()
}

@Composable
private fun CaseRow(case: InteractionCase, now: Instant) {
    val mine = case.actionsAt(now) != InteractionActions()
    ListItem(
        headlineContent = {
            val fallback = if (case.kind == InteractionKind.APPROVAL) R.string.inbox_approval else R.string.inbox_question
            Text(case.actionSummary.ifBlank { stringResource(fallback) }, maxLines = 3)
        },
        overlineContent = { Text(stringResource(if (mine) R.string.inbox_waiting_for_you else R.string.inbox_view_only)) },
        supportingContent = {
            Column {
                val agent = case.agentName.ifBlank { case.agentKey }
                if (agent.isNotBlank()) Text(stringResource(R.string.inbox_from_agent, agent))
                case.deadlineAt?.let { Text(stringResource(R.string.inbox_deadline, relativeTime(it, now))) }
            }
        },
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
