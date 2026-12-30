package com.nextlevelbuilder.dewee.ui.automation

import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.auth.CustomTabsBrowserLauncher
import com.nextlevelbuilder.dewee.automation.AutomationAction
import com.nextlevelbuilder.dewee.automation.AutomationChange
import com.nextlevelbuilder.dewee.automation.AutomationProblem
import com.nextlevelbuilder.dewee.automation.AutomationStore
import com.nextlevelbuilder.dewee.automation.AutomationView
import com.nextlevelbuilder.dewee.core.AutomationSpend
import com.nextlevelbuilder.dewee.core.AutomationState
import com.nextlevelbuilder.dewee.core.DailyLimit
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.more.formatMoney
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.Fact
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore
import java.util.Locale

/**
 * The way to Pause all from every tab, saying in words what a person wants to know first: whether
 * things are paused, and what today cost. Nothing is shown for a server without the control.
 */
@Composable
fun AutomationEntry(open: WorkspaceStore.Access.Ready<WorkspaceFeatures>, onOpen: () -> Unit) {
    val access by open.session.access.collectAsStateWithLifecycle()
    if (!access.supports.automationControls) return
    val store = open.features.automation
    val load by store.status.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.status.ensureLoaded() }
    val view = (load as? LoadState.Content)?.value
    if (view == AutomationView.Off) return
    val state = (view as? AutomationView.Known)?.state
    val today = state?.spend?.todayUsd
    val label = when {
        state?.active == true || state?.spend?.budgetPaused == true -> stringResource(R.string.automation_entry_paused)
        today != null -> stringResource(
            if (state.canManage) R.string.automation_entry_spend else R.string.automation_entry_spend_member,
            formatMoney(today, "USD", appLocale()),
        )
        else -> stringResource(R.string.automation_entry)
    }
    TextButton(onClick = onOpen, modifier = Modifier.outdented()) { Text(label) }
}

@Composable
fun AutomationScreen(graph: AppGraph, session: WorkspaceSession, store: AutomationStore, onBack: () -> Unit) {
    val load by store.status.state.collectAsStateWithLifecycle()
    val isRefreshing by store.status.isRefreshing.collectAsStateWithLifecycle()
    val change by store.change.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.status.refresh() }
    Column(Modifier.fillMaxSize()) {
        DetailHeader(stringResource(R.string.automation_title), onBack)
        if (isRefreshing) LinearProgressIndicator(Modifier.padding(horizontal = 16.dp))
        change?.problem?.let { problem ->
            val view = (load as? LoadState.Content)?.value as? AutomationView.Known
            val canRetry = problem.canRetry && !isRefreshing && view != null
            FailureBanner(
                message = stringResource(problemText(problem, change?.action)),
                requestId = change?.requestId,
                actionLabel = if (canRetry) stringResource(R.string.action_retry) else null,
                onAction = store::retry,
                onDismiss = store::dismiss,
            )
        }
        LoadStateView(load, emptyTitle = "", emptyBody = "", onRetry = store.status::refresh) { view ->
            Column(
                modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                when (view) {
                    AutomationView.Off -> Text(stringResource(R.string.automation_off))
                    AutomationView.NeedsSignIn -> {
                        val access by session.access.collectAsStateWithLifecycle()
                        val context = LocalContext.current
                        Text(stringResource(R.string.automation_needs_sign_in))
                        var asks by rememberSaveable { mutableStateOf(false) }
                        Button(onClick = { asks = true }) { Text(stringResource(R.string.signin_button)) }
                        if (asks) {
                            SignInAgainDialog({ asks = false }) {
                                graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports)
                            }
                        }
                    }
                    is AutomationView.Known -> Status(view.state, change, store)
                }
            }
        }
    }
    change?.takeIf { it.isAsking }?.let { asked ->
        val pauses = asked.action == AutomationAction.PAUSE
        ConfirmDialog(
            title = stringResource(if (pauses) R.string.automation_pause_title else R.string.automation_resume_title),
            paragraphs = listOf(stringResource(if (pauses) R.string.automation_pause_body else R.string.automation_resume_body)),
            dismissLabel = stringResource(R.string.automation_cancel),
            onDismiss = store::dismiss,
            confirmLabel = stringResource(if (pauses) R.string.automation_pause else R.string.automation_resume),
            isDestructive = pauses,
            onConfirm = store::confirm,
        )
    }
}

@Composable
private fun Status(state: AutomationState, change: AutomationChange?, store: AutomationStore) {
    val locale = appLocale()
    Text(
        text = stringResource(
            when {
                state.active -> R.string.automation_paused
                state.spend?.budgetPaused == true -> R.string.automation_budget_paused
                else -> R.string.automation_running
            },
        ),
        style = MaterialTheme.typography.titleMedium,
        modifier = Modifier.semantics {
            heading()
            liveRegion = LiveRegionMode.Polite
        },
    )
    state.pausedAt?.takeIf { state.active }?.let(::wireInstantOrNull)?.let {
        Text(stringResource(R.string.automation_paused_since, formatMoment(it, locale)))
    }
    if (state.partialFailure) Text(stringResource(R.string.automation_partial))
    val sending = change?.isSending == true
    if (state.canManage) {
        if (state.active) {
            Button(onClick = { store.ask(AutomationAction.RESUME) }, enabled = !sending) {
                Text(stringResource(if (sending) R.string.automation_sending else R.string.automation_resume))
            }
        }
        // Pausing again stays offered after a partial failure, to catch what was left running.
        if (!state.active || state.partialFailure) {
            val pause = { store.ask(AutomationAction.PAUSE) }
            val words = stringResource(if (sending) R.string.automation_sending else R.string.automation_pause)
            if (state.active) {
                OutlinedButton(onClick = pause, enabled = !sending) { Text(words) }
            } else {
                Button(onClick = pause, enabled = !sending) { Text(words) }
            }
        }
    } else {
        Text(stringResource(R.string.automation_member))
    }
    state.running?.let { Fact(R.string.automation_now, pluralStringResource(R.plurals.automation_items, it.toPlural(), it)) }
    if (state.active) Fact(R.string.automation_held, pluralStringResource(R.plurals.automation_items, state.totals.paused.toPlural(), state.totals.paused))
    state.categories.forEach { (name, counts) ->
        val label = categoryLabel(name) ?: return@forEach
        if (counts.running > 0 || counts.paused > 0) {
            Fact(stringResource(label), stringResource(R.string.automation_category, counts.running, counts.paused))
        }
    }
    Spend(state.spend, locale)
}

@Composable
private fun Spend(spend: AutomationSpend?, locale: Locale) {
    // A member's status may carry no spend at all; that is not a spend of nothing or a missing limit.
    if (spend == null) {
        Text(stringResource(R.string.automation_spend_unavailable))
        return
    }
    val unknown = stringResource(R.string.automation_unknown)
    Fact(R.string.automation_spend_today, spend.todayUsd?.let { formatMoney(it, "USD", locale) } ?: unknown)
    val limit = when (val value = spend.limit) {
        is DailyLimit.Amount -> formatMoney(value.usd, "USD", locale)
        DailyLimit.None -> stringResource(R.string.automation_no_limit)
        DailyLimit.Unknown -> unknown
    }
    Fact(R.string.automation_daily_limit, limit)
}

private fun Long.toPlural(): Int = coerceIn(0, Int.MAX_VALUE.toLong()).toInt()

/** A category this build does not know is counted in the totals and not named. */
@StringRes
private fun categoryLabel(name: String): Int? = when (name) {
    "cron" -> R.string.automation_cron
    "proactive" -> R.string.automation_proactive
    "team_room" -> R.string.automation_team_room
    "devbox_work" -> R.string.automation_devbox_work
    "workflow" -> R.string.automation_workflow
    "heartbeat" -> R.string.automation_heartbeat
    "event_triggers" -> R.string.automation_event_triggers
    "work_center" -> R.string.automation_work_center
    "consolidation" -> R.string.automation_consolidation
    "active_runs" -> R.string.automation_active_runs
    "delegations" -> R.string.automation_delegations
    else -> null
}

@StringRes
private fun problemText(problem: AutomationProblem, action: AutomationAction?): Int = when (problem) {
    AutomationProblem.UNCONFIRMED -> R.string.automation_problem_unconfirmed
    AutomationProblem.NOT_SENT -> R.string.automation_problem_not_sent
    AutomationProblem.RATE_LIMITED -> R.string.problem_rate_limited
    AutomationProblem.BUSY -> R.string.automation_problem_busy
    AutomationProblem.SPEND_LIMIT -> R.string.automation_problem_spend
    AutomationProblem.DENIED -> R.string.automation_member
    AutomationProblem.NEEDS_SIGN_IN -> R.string.automation_needs_sign_in
    AutomationProblem.UNAVAILABLE -> R.string.automation_off
    AutomationProblem.REFUSED ->
        if (action == AutomationAction.RESUME) R.string.automation_problem_resume else R.string.automation_problem_pause
}
