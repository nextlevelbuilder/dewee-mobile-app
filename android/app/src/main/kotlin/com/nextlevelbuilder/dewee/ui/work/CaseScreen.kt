package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import com.nextlevelbuilder.dewee.core.InteractionChoice
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.Alignment
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Checkbox
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.Row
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
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.InteractionActions
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionDecision
import com.nextlevelbuilder.dewee.core.InteractionDecisions
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.Fact
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.SecureScreen
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.work.isSameCaseAs
import com.nextlevelbuilder.dewee.work.mustChooseElsewhere
import com.nextlevelbuilder.dewee.work.offeredAt
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import java.time.Instant

/** One question or approval an agent opened with a person, and the answer when it is this person's. */
@Composable
fun CaseScreen(features: WorkspaceFeatures, id: String, navigator: ShellNavigator) {
    SecureScreen()
    val detail = rememberLiveRead(features.session, id) { features.caseDesk.read(id) }
    val now by rememberNow()
    val title = stringResource(R.string.case_title)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack = { navigator.back() })
        LiveReadView(detail, title, stringResource(R.string.approval_missing)) { CaseContent(features, it, now, navigator, detail::refresh) }
    }
}

/** What the person is asked to confirm, with the case exactly as it was on screen. */
private class CaseConfirm(val read: InteractionCase, val decision: InteractionDecision, val response: String?)

@Composable
private fun CaseContent(
    features: WorkspaceFeatures,
    case: InteractionCase,
    now: Instant,
    navigator: ShellNavigator,
    onRefresh: () -> Unit,
) {
    val desk = features.caseDesk
    val attempts by desk.attempts.collectAsStateWithLifecycle()
    val attempt = attempts[case.id]
    val offered = case.offeredAt(now)
    val agent = case.agentName.ifBlank { case.agentKey }.ifBlank { stringResource(R.string.decision_an_agent) }
    val expired = case.state == InteractionState.PENDING && case.deadlineAt?.isAfter(now) == false
    val stillOpen = case.state == InteractionState.PENDING && !expired

    var answer by rememberSaveable(case.id) { mutableStateOf("") }
    // The picked option ids; they go back to the server and are never shown.
    var picked by rememberSaveable(case.id) { mutableStateOf(listOf<String>()) }
    // Not saved: after the process died the case is read, and confirmed, again.
    var confirming by remember { mutableStateOf<CaseConfirm?>(null) }
    var changed by remember { mutableStateOf(false) }
    val confirmed = confirming
    val stillAsRead = confirmed != null && offered != InteractionActions() && confirmed.read.isSameCaseAs(case)
    LaunchedEffect(confirmed, stillAsRead) {
        if (confirmed != null && !stillAsRead) {
            confirming = null
            changed = stillOpen
        }
    }
    val ask: (InteractionDecision, String?) -> Unit = { decision, response ->
        changed = false
        confirming = CaseConfirm(case, decision, response)
    }

    DetailBody {
        Text(
            text = stringResource(if (expired) R.string.case_state_expired else caseStateLabel(case.state)),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.semantics { heading() },
        )
        if (attempt != null) {
            DecisionStatus(attempt, stillOpen, text = { outcomeText(it, caseDoneText(attempt.decision.decision)) }) {
                desk.dismiss(case.id)
                onRefresh()
            }
        }
        if (changed) Notice(stringResource(R.string.decision_changed))
        CaseFacts(case, agent, now)
        // Asking for more leaves the case open, so it can still be decided afterwards.
        val mayDecide = attempt == null ||
            (attempt.outcome == DecisionOutcome.Resolved && attempt.decision.decision == InteractionDecision.ASK_MORE)
        if (stillOpen && mayDecide) {
            CaseActions(case, offered, now, answer, onAnswer = { answer = it }, picked, onPick = { picked = it }, ask)
        }
        if (!stillOpen || attempt?.outcome == DecisionOutcome.Resolved) NextItem(features, AppRoute.Case(case.id), now, navigator)
        case.runId?.let(AppRoute::Run)?.takeIf { it.isValid }?.let { run ->
            OutlinedButton(onClick = { navigator.open(run) }) { Text(stringResource(R.string.case_open_run)) }
        }
        TechnicalDetails(
            R.string.case_code to case.code,
            R.string.case_id to case.id,
            R.string.case_hash to case.actionHash,
            R.string.case_trace_id to case.traceId,
        )
    }

    if (confirmed != null && stillAsRead) {
        ConfirmCase(confirmed, agent, onCancel = { confirming = null }) {
            confirming = null
            desk.decide(confirmed.read, confirmed.decision, confirmed.response)
        }
    }
}

@Composable
private fun CaseFacts(case: InteractionCase, agent: String, now: Instant) {
    Fact(R.string.case_asked_by, agent)
    if (case.kind == InteractionKind.APPROVAL) {
        val action = case.actionSummary.ifBlank { stringResource(R.string.inbox_approval) }
        ExactText(R.string.case_facts, action, isCommand = case.commandExecution != null)
    } else {
        Text(case.actionSummary.ifBlank { stringResource(R.string.inbox_question) }, style = MaterialTheme.typography.bodyLarge)
    }
    case.actionFacts.forEach { fact -> Fact(fact.label, if (fact.withheld) stringResource(R.string.case_withheld) else fact.value) }
    riskLabel(case.risk)?.let { Fact(R.string.approval_risk, stringResource(it)) }
    case.deadlineAt?.let { Fact(R.string.case_deadline, relativeTime(it, now)) }
    if (case.state != InteractionState.PENDING) {
        // A choice is answered with option ids: their names are shown, or nothing.
        val response = case.response.orEmpty()
        Fact(R.string.case_response, if (case.isChoice) case.choice?.labels(response).orEmpty().joinToString(", ") else response)
        case.commandExecution?.let { Fact(R.string.case_execution, stringResource(executionText(it.outcome))) }
        Fact(R.string.case_result, case.executionResult.orEmpty())
    }
}

/** The options of a private choice, one or several as the agent asked. */
@Composable
private fun ChoiceOptions(choice: InteractionChoice, picked: List<String>, onPick: (List<String>) -> Unit) {
    if (choice.title.isNotBlank()) Text(choice.title, style = MaterialTheme.typography.titleMedium)
    if (choice.body.isNotBlank()) Text(choice.body, style = MaterialTheme.typography.bodyLarge)
    Text(
        stringResource(if (choice.multi) R.string.case_choice_many else R.string.case_choice_one),
        style = MaterialTheme.typography.labelLarge,
    )
    Column(if (choice.multi) Modifier else Modifier.selectableGroup()) {
        choice.options.forEach { option ->
            val on = option.id in picked
            val row = if (choice.multi) {
                Modifier.toggleable(value = on, role = Role.Checkbox) { onPick(if (it) picked + option.id else picked - option.id) }
            } else {
                Modifier.selectable(selected = on, role = Role.RadioButton) { onPick(listOf(option.id)) }
            }
            Row(Modifier.fillMaxWidth().then(row).heightIn(min = 48.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (choice.multi) Checkbox(checked = on, onCheckedChange = null) else RadioButton(selected = on, onClick = null)
                Column(Modifier.padding(start = 12.dp)) {
                    Text(option.label, style = MaterialTheme.typography.bodyLarge)
                    if (option.description.isNotBlank()) {
                        Text(option.description, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

/** What this person can do with an open case, or why nothing can be done here. */
@Composable
private fun CaseActions(
    case: InteractionCase,
    offered: InteractionActions,
    now: Instant,
    answer: String,
    onAnswer: (String) -> Unit,
    picked: List<String>,
    onPick: (List<String>) -> Unit,
    ask: (InteractionDecision, String?) -> Unit,
) {
    when {
        case.mirrorsApproval -> Notice(stringResource(R.string.case_mirrored))
        !case.canDecide -> Notice(stringResource(R.string.case_read_only), title = stringResource(R.string.decision_not_yours_title))
        case.mustChooseElsewhere(now) -> Notice(stringResource(R.string.case_choice_body), title = stringResource(R.string.case_choice_title))
        offered == InteractionActions() -> Notice(stringResource(R.string.case_no_action))
    }
    val choice = case.choice?.takeIf { case.isChoice }
    if (offered.canRespond && choice != null) {
        // An option that is gone from the live case is no longer picked.
        val selected = picked.filter { id -> choice.options.any { it.id == id } }
        ChoiceOptions(choice, selected, onPick)
        val response = choice.response(selected)
        Button(onClick = { ask(InteractionDecision.RESPOND, response) }, enabled = response != null) {
            Text(stringResource(R.string.case_send))
        }
    } else if (offered.canRespond) {
        DecisionTextField(
            value = answer,
            onChange = onAnswer,
            label = stringResource(R.string.case_answer),
            max = InteractionDecisions.RESPONSE_MAX,
            placeholder = stringResource(R.string.case_answer_hint),
        )
        Button(
            onClick = { ask(InteractionDecision.RESPOND, answer) },
            enabled = InteractionDecisions.body(case, InteractionDecision.RESPOND, answer) != null,
        ) { Text(stringResource(R.string.case_send)) }
    }
    if (offered.canDeny && !offered.canApprove) Notice(stringResource(R.string.case_approve_off_withheld))
    if (offered.canApprove || offered.canDeny) {
        DecisionButtons(
            approve = R.string.case_approve,
            onApprove = if (offered.canApprove) ({ ask(InteractionDecision.APPROVE, null) }) else null,
            deny = R.string.case_deny,
            onDeny = if (offered.canDeny) ({ ask(InteractionDecision.DENY, null) }) else null,
        )
    }
    if (offered.canAskMore) {
        TextButton(onClick = { ask(InteractionDecision.ASK_MORE, null) }, modifier = Modifier.outdented()) { Text(stringResource(R.string.case_ask_more)) }
    }
}

@Composable
private fun ConfirmCase(confirm: CaseConfirm, agent: String, onCancel: () -> Unit, onConfirm: () -> Unit) {
    val (title, body, button) = when (confirm.decision) {
        InteractionDecision.APPROVE ->
            Triple(R.string.case_confirm_approve_title, R.string.case_confirm_approve_body, R.string.case_confirm_approve_button)
        InteractionDecision.DENY ->
            Triple(R.string.case_confirm_deny_title, R.string.case_confirm_deny_body, R.string.case_confirm_deny_button)
        InteractionDecision.RESPOND ->
            Triple(R.string.case_confirm_answer_title, R.string.case_confirm_answer_body, R.string.case_confirm_answer_button)
        InteractionDecision.ASK_MORE ->
            Triple(R.string.case_confirm_more_title, R.string.case_confirm_more_body, R.string.case_confirm_more_button)
    }
    ConfirmDialog(
        title = stringResource(title),
        paragraphs = listOf(stringResource(body, agent)),
        confirmLabel = stringResource(button),
        onConfirm = onConfirm,
        dismissLabel = stringResource(R.string.decision_cancel),
        onDismiss = onCancel,
        exact = confirm.response?.let { confirm.read.choice?.labels(it)?.joinToString("\n")?.ifEmpty { null } ?: it }
            ?: confirmedAction(confirm.read),
        exactIsCommand = confirm.response == null && confirm.read.commandExecution != null,
        isDestructive = confirm.decision == InteractionDecision.DENY,
        secure = true,
    )
}

/** The action with every fact that was served, so the last look shows all of what is approved. */
private fun confirmedAction(case: InteractionCase): String =
    (listOf(case.actionSummary) + case.actionFacts.filterNot { it.withheld }.map { "${it.label}: ${it.value}" })
        .filter { it.isNotBlank() }.joinToString("\n")
