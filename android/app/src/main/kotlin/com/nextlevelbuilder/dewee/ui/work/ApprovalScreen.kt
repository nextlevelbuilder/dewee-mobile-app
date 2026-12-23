package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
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
import com.nextlevelbuilder.dewee.core.Agent
import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalDecisions
import com.nextlevelbuilder.dewee.core.ApprovalRequester
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.Fact
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.SecureScreen
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.ApprovalDetail
import com.nextlevelbuilder.dewee.work.approveOff
import com.nextlevelbuilder.dewee.work.isSameRequestAs
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import java.time.Instant

/** One request for approval: exactly what would run, who asked, and the decision when it is this person's. */
@Composable
fun ApprovalScreen(features: WorkspaceFeatures, id: String, userId: String?, navigator: ShellNavigator) {
    SecureScreen()
    val detail = rememberLiveRead(features.session, id) { features.approvalDesk.read(id) }
    val agents = rememberAgents(features)
    val now by rememberNow()
    val title = stringResource(R.string.approval_title)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack = { navigator.back() })
        LiveReadView(detail, title, stringResource(R.string.approval_missing)) { value ->
            ApprovalContent(features, value, agents, userId, now, navigator, detail::refresh)
        }
    }
}

/** What the person is asked to confirm, with the approval exactly as it was on screen. */
private class ApprovalConfirm(val read: Approval, val approve: Boolean)

@Composable
private fun ApprovalContent(
    features: WorkspaceFeatures,
    detail: ApprovalDetail,
    agents: List<Agent>,
    userId: String?,
    now: Instant,
    navigator: ShellNavigator,
    onRefresh: () -> Unit,
) {
    val desk = features.approvalDesk
    val approval = detail.approval
    val attempts by desk.attempts.collectAsStateWithLifecycle()
    val held by desk.held.collectAsStateWithLifecycle()
    val access by features.session.access.collectAsStateWithLifecycle()
    val attempt = attempts[approval.id]
    val actionability = approval.actionabilityAt(now, detail.canDecide)
    val open = actionability as? ApprovalActionability.Open
    val requester = requesterName(approval, agents, userId)
    val agent = agentName(agents, (approval.requester as? ApprovalRequester.Agent)?.id ?: approval.agentId.orEmpty())

    // Not saved: after the process died the request is read, and confirmed, again.
    var confirming by remember { mutableStateOf<ApprovalConfirm?>(null) }
    var changed by remember { mutableStateOf(false) }
    val confirmed = confirming
    val stillAsRead = confirmed != null && open != null && confirmed.read.isSameRequestAs(approval)
    LaunchedEffect(confirmed, stillAsRead) {
        if (confirmed != null && !stillAsRead) {
            confirming = null
            changed = open != null
        }
    }

    DetailBody {
        Text(
            text = stringResource(approvalStatusLabel(approval, actionability, isOwnRequest(approval, userId))),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.semantics { heading() },
        )
        if (attempt != null) {
            val done = when {
                !attempt.decision.approved -> R.string.approval_done_denied
                approval.isWorkflow -> R.string.approval_done_approved_workflow
                else -> R.string.approval_done_approved
            }
            DecisionStatus(attempt, stillOpen = open != null, text = { outcomeText(it, done) }) {
                desk.dismiss(approval.id)
                onRefresh()
            }
        }
        if (changed) Notice(stringResource(R.string.decision_changed))
        ApprovalFacts(approval, requester, now)
        approval.resolvedAt?.let { Text(stringResource(R.string.approval_decided_at, relativeTime(it, now))) }
        // Told to the person who asked only, like what became of the command.
        if (isOwnRequest(approval, userId)) Fact(R.string.approval_decision_reason, approval.decisionReason.orEmpty())
        when (actionability) {
            is ApprovalActionability.Open -> if (attempt == null) {
                val off = approveOff(approval, actionability, held[approval.id])
                if (off != null) Notice(stringResource(if (actionability.canDeny) approveOffText(off) else R.string.approval_deny_off))
                DecisionButtons(
                    approve = if (approval.isWorkflow) R.string.case_approve else R.string.approval_approve,
                    onApprove = if (off == null) ({ changed = false; confirming = ApprovalConfirm(approval, approve = true) }) else null,
                    deny = R.string.approval_deny,
                    onDeny = if (actionability.canDeny) ({ changed = false; confirming = ApprovalConfirm(approval, approve = false) }) else null,
                )
            }
            ApprovalActionability.WaitingForOthers -> Notice(stringResource(notYoursText(access.role.canManageWorkspace)))
            ApprovalActionability.Expired -> Notice(
                stringResource(if (approval.isWorkflow) R.string.approval_expired_note_workflow else R.string.approval_expired_note),
            )
            ApprovalActionability.Closed -> Unit
        }
        if (open == null || attempt?.outcome == DecisionOutcome.Resolved) NextItem(features, AppRoute.Approval(approval.id), now, navigator)
        chatOf(approval, userId)?.let { chat ->
            OutlinedButton(onClick = { navigator.open(chat) }) { Text(stringResource(R.string.approval_open_chat)) }
        }
        TechnicalDetails(
            R.string.approval_id to approval.id,
            R.string.approval_hash to approval.commandHash,
            R.string.approval_agent_id to approval.agentId,
            R.string.approval_risk_class to approval.riskClass,
            R.string.approval_workflow_id to approval.evidenceText("workflow_id"),
            R.string.approval_run_id to approval.evidenceText("run_id"),
        )
    }

    if (confirmed != null && stillAsRead) {
        ConfirmApproval(
            confirm = confirmed,
            agent = agent,
            onCancel = { confirming = null },
            onDecide = { reason ->
                confirming = null
                if (confirmed.approve) desk.approve(confirmed.read) else desk.deny(confirmed.read, reason)
            },
        )
    }
}

@Composable
private fun ApprovalFacts(approval: Approval, requester: String, now: Instant) {
    if (approval.isWorkflow) {
        val publish = approval.isWorkflowPublish
        Fact(R.string.approval_kind, stringResource(if (publish) R.string.approval_kind_publish else R.string.approval_kind_step))
        Text(approval.summary, style = MaterialTheme.typography.bodyLarge)
        Fact(R.string.approval_workflow_effect, stringResource(if (publish) R.string.approval_publish_effect else R.string.approval_step_effect))
        Fact(R.string.approval_workflow_version, approval.evidenceText("version").orEmpty())
        Fact(R.string.approval_workflow_step, approval.evidenceText("node_id").orEmpty())
        Fact(R.string.approval_workflow_steps, approval.evidenceText("node_count").orEmpty())
        Fact(R.string.approval_workflow_side_effects, approval.evidenceText("side_effect_nodes").orEmpty())
        if (approval.command.isNotBlank() && approval.command != approval.summary) ExactText(R.string.approval_command, approval.command)
    } else {
        approvalPreview(approval)?.let { Text(it, style = MaterialTheme.typography.titleLarge) }
        if (approval.command.isNotBlank()) ExactText(R.string.approval_command, approval.command)
        Fact(R.string.approval_folder, approval.workingDirectory.ifBlank { stringResource(R.string.approval_folder_default) })
    }
    Fact(R.string.approval_requested_by, requester)
    Fact(R.string.approval_rule, approval.matchedRule)
    Fact(if (approval.isWorkflow) R.string.approval_workflow_reason else R.string.approval_agent_reason, approval.requestReason)
    Fact(R.string.approval_effects, approval.expectedEffects)
    approvalRiskLabel(approval.riskClass)?.let { Fact(R.string.approval_risk, stringResource(it)) }
    approval.createdAt?.let { Fact(R.string.approval_asked, relativeTime(it, now)) }
    // Once decided nothing is left to run out.
    approval.expiresAt?.takeIf { approval.resolvedAt == null }?.let { Fact(if (it.isAfter(now)) R.string.approval_expires else R.string.approval_expired_at, relativeTime(it, now)) }
}

@Composable
private fun ConfirmApproval(confirm: ApprovalConfirm, agent: String, onCancel: () -> Unit, onDecide: (reason: String) -> Unit) {
    val approval = confirm.read
    var reason by rememberSaveable(approval.id) { mutableStateOf("") }
    val exact = approval.command.ifBlank { approval.summary }
    if (confirm.approve) {
        ConfirmDialog(
            title = stringResource(R.string.approval_confirm_title),
            paragraphs = listOf(
                when {
                    approval.isWorkflowPublish -> stringResource(R.string.approval_confirm_publish)
                    approval.isWorkflow -> stringResource(R.string.approval_confirm_step)
                    else -> stringResource(R.string.approval_confirm_body, agent)
                },
            ),
            confirmLabel = stringResource(if (approval.isWorkflow) R.string.approval_confirm_button_workflow else R.string.approval_confirm_button),
            onConfirm = { onDecide("") },
            dismissLabel = stringResource(R.string.decision_cancel),
            onDismiss = onCancel,
            exact = exact,
            exactIsCommand = approval.command.isNotBlank(),
            secure = true,
            isDestructive = false,
        )
        return
    }
    ConfirmDialog(
        title = stringResource(R.string.approval_deny_title),
        paragraphs = listOf(
            when {
                approval.isWorkflowPublish -> stringResource(R.string.approval_deny_body_publish)
                approval.isWorkflow -> stringResource(R.string.approval_deny_body_step)
                else -> stringResource(R.string.approval_deny_body, agent)
            },
        ),
        confirmLabel = stringResource(R.string.approval_deny_button),
        onConfirm = { onDecide(reason) },
        dismissLabel = stringResource(R.string.decision_cancel),
        onDismiss = onCancel,
        exact = exact,
        exactIsCommand = approval.command.isNotBlank(),
        secure = true,
        canConfirm = ApprovalDecisions.deny(approval, reason) != null,
    ) {
        DecisionTextField(
            value = reason,
            onChange = { reason = it },
            label = stringResource(R.string.approval_reason),
            max = ApprovalDecisions.REASON_MAX,
            placeholder = stringResource(if (approval.isWorkflow) R.string.approval_reason_hint_workflow else R.string.approval_reason_hint),
            suggestions = listOf(R.string.approval_quick_unneeded, R.string.approval_quick_risky, R.string.approval_quick_explain)
                .map { stringResource(it) },
        )
    }
}

/** The agent that asked, and for whom. A request that names nobody says so. */
@Composable
private fun requesterName(approval: Approval, agents: List<Agent>, userId: String?): String {
    val isOwn = isOwnRequest(approval, userId)
    val namesPerson = approval.requesterUserId.isNotEmpty()
    return when (val who = approval.requester) {
        is ApprovalRequester.Agent -> {
            val agent = agentName(agents, who.id)
            when {
                isOwn -> stringResource(R.string.approval_agent_for_you, agent)
                namesPerson -> stringResource(R.string.approval_agent_for_other, agent)
                else -> agent
            }
        }
        is ApprovalRequester.Person -> stringResource(
            when {
                isOwn -> R.string.approval_you
                namesPerson -> R.string.approval_person
                else -> R.string.approval_requester_unknown
            },
        )
        ApprovalRequester.Unknown -> stringResource(R.string.approval_requester_unknown)
    }
}

@Composable
internal fun agentName(agents: List<Agent>, idOrKey: String): String =
    knownAgentName(agents, idOrKey) ?: stringResource(R.string.decision_an_agent)

internal fun knownAgentName(agents: List<Agent>, idOrKey: String): String? =
    agents.firstOrNull { it.id == idOrKey || it.key == idOrKey }?.name?.ifBlank { null }

/** The agents this member may see, to name one by its id; empty until read, or where they are not offered. */
@Composable
internal fun rememberAgents(features: WorkspaceFeatures): List<Agent> {
    val access by features.session.access.collectAsStateWithLifecycle()
    val isOn = access.isOn(CapabilityGroup.AGENTS)
    val read = rememberLiveRead(features.session, "agents") { features.relay.agents(features.session.workspaceId).agents }
    LaunchedEffect(read, isOn) { if (isOn) read.ensureLoaded() }
    val state by read.state.collectAsStateWithLifecycle()
    return (state as? LoadState.Content)?.value.orEmpty()
}

/** Goes on to the next item that waits for this person, in place of the one just dealt with. */
@Composable
internal fun NextItem(features: WorkspaceFeatures, current: AppRoute, now: Instant, navigator: ShellNavigator) {
    val inbox by features.inbox.items.state.collectAsStateWithLifecycle()
    val items = (inbox as? LoadState.Content)?.value
    // Closed somewhere else: a list that still holds it is read again, and once is enough.
    val isStillListed = items?.queue(now)?.any { it.route == current } == true
    LaunchedEffect(current, isStillListed) { if (isStillListed) features.inbox.items.refresh() }
    val next = items?.nextAfter(current, now) ?: return
    OutlinedButton(onClick = { navigator.replace(current, next) }) { Text(stringResource(R.string.decision_next)) }
}
