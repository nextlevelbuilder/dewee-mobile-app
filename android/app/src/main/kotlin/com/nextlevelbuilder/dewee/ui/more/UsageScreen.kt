package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import com.nextlevelbuilder.dewee.more.capsWriteState
import com.nextlevelbuilder.dewee.more.SpendCapStore
import com.nextlevelbuilder.dewee.core.followsAgentBudget
import com.nextlevelbuilder.dewee.core.FeatureState
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.material3.TextButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Button
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.QuotaWindow
import com.nextlevelbuilder.dewee.core.Usage
import com.nextlevelbuilder.dewee.core.UsageBreakdownRow
import com.nextlevelbuilder.dewee.core.UsageCapPolicy
import com.nextlevelbuilder.dewee.core.UsageCapWindow
import com.nextlevelbuilder.dewee.core.UsageCaps
import com.nextlevelbuilder.dewee.core.UsageGroupBy
import com.nextlevelbuilder.dewee.core.UsageQuota
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.MoreStores
import com.nextlevelbuilder.dewee.more.UsageChoice
import com.nextlevelbuilder.dewee.more.UsagePeriod
import com.nextlevelbuilder.dewee.more.formatCount
import com.nextlevelbuilder.dewee.more.formatMicros
import com.nextlevelbuilder.dewee.more.formatMoney
import com.nextlevelbuilder.dewee.more.formatUtc
import com.nextlevelbuilder.dewee.more.isUnused
import com.nextlevelbuilder.dewee.more.refusesEveryRun
import com.nextlevelbuilder.dewee.more.usedShare
import com.nextlevelbuilder.dewee.more.windowOf
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/**
 * What the workspace used, its spend caps and today's requests. An owner or admin changes the caps
 * here; nothing is bought here.
 */
@Composable
fun UsageScreen(session: WorkspaceSession, stores: MoreStores, onSignIn: () -> Unit, onBack: () -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    val shown by stores.usage.spend.shown.collectAsStateWithLifecycle()
    LaunchedEffect(stores) { if (stores.usage.spend.shown.value == null) stores.usage.spend.choose(UsageChoice()) }
    var askSignIn by rememberSaveable { mutableStateOf(false) }
    if (askSignIn) SignInAgainDialog(onDismiss = { askSignIn = false }, onSignIn = onSignIn)
    val write = capsWriteState(access.capabilities)
    SpendCapDialog(stores.spendCaps)
    val choice = shown?.choice ?: UsageChoice()
    MoreDetail(stringResource(R.string.more_usage), onBack) {
        ScrollingText {
            Choices(
                listOf(
                    UsagePeriod.THIS_MONTH to stringResource(R.string.more_usage_this_month),
                    UsagePeriod.LAST_MONTH to stringResource(R.string.more_usage_last_month),
                ),
                choice.period,
            ) { if (it != choice.period) stores.usage.spend.choose(choice.copy(period = it)) }
            shown?.let { current ->
                Part(current.live) { usage ->
                    Spend(usage, choice, agentNames(stores, access.isOn(CapabilityGroup.CHAT) && choice.groupBy == UsageGroupBy.AGENT)) {
                        if (it != choice.groupBy) stores.usage.spend.choose(choice.copy(groupBy = it))
                    }
                }
            }
            HorizontalDivider()
            Subheading(stringResource(R.string.more_caps))
            if (access.role.canManageWorkspace) {
                if (write == FeatureState.SCOPE_REQUIRED) {
                    OutlinedButton(onClick = { askSignIn = true }) { Text(stringResource(R.string.cap_sign_in)) }
                }
                val editor = stores.spendCaps.takeIf { write == FeatureState.ON }
                Part(stores.usage.caps) { Caps(it, editor) }
                if (editor != null) {
                    Button(onClick = editor::add) { Text(stringResource(R.string.cap_add)) }
                }
            } else {
                Supporting(stringResource(R.string.more_caps_admin_only))
            }
            HorizontalDivider()
            Subheading(stringResource(R.string.more_quota))
            Part(stores.usage.quota) { Quota(it) }
        }
    }
}

/** One of several reads on a screen: each loads, fails and retries by itself. */
@Composable
private fun <T> Part(read: LiveRead<T>, content: @Composable (T) -> Unit) {
    val state by read.state.collectAsStateWithLifecycle()
    LaunchedEffect(read) { read.ensureLoaded() }
    when (val current = state) {
        LoadState.Loading -> Supporting(stringResource(R.string.state_loading))
        LoadState.Empty, LoadState.SignedOut -> Unit
        is Problem -> PartFailure(current, stringResource(problemBody(current)), read::refresh)
        is LoadState.Content -> {
            current.problem?.let { PartFailure(it, stringResource(R.string.state_stale, stringResource(problemBody(it))), read::refresh) }
            content(current.value)
        }
    }
}

@Composable
private fun PartFailure(problem: Problem, message: String, onRetry: () -> Unit) =
    FailureBanner(message, problem.requestId, stringResource(R.string.action_retry), onRetry)

/** The names of the agents a breakdown is about, once they are read; until then it shows their keys. */
@Composable
private fun agentNames(stores: MoreStores, isWanted: Boolean): Map<String, String> {
    val agents by stores.agents.state.collectAsStateWithLifecycle()
    LaunchedEffect(stores, isWanted) { if (isWanted) stores.agents.ensureLoaded() }
    if (!isWanted) return emptyMap()
    return (agents as? LoadState.Content)?.value?.agents.orEmpty().filter { it.name.isNotBlank() }.associate { it.key to it.name }
}

@Composable
private fun Spend(usage: Usage, choice: UsageChoice, names: Map<String, String>, onGroupBy: (UsageGroupBy) -> Unit) {
    val locale = appLocale()
    if (usage.isUnused) {
        Supporting(stringResource(R.string.more_usage_none))
    } else {
        Column(Modifier.semantics(mergeDescendants = true) {}) {
            Supporting(stringResource(R.string.more_usage_spent))
            Text(formatMoney(usage.totalCost, usage.currency, locale), style = MaterialTheme.typography.headlineMedium)
        }
        Supporting(stringResource(R.string.more_usage_estimate))
        ValueRow(stringResource(R.string.more_usage_requests), formatCount(usage.totalRequests, locale))
        ValueRow(stringResource(R.string.more_usage_input_tokens), formatCount(usage.totalInputTokens, locale))
        ValueRow(stringResource(R.string.more_usage_output_tokens), formatCount(usage.totalOutputTokens, locale))
        if (usage.totalErrors > 0) ValueRow(stringResource(R.string.more_usage_errors), formatCount(usage.totalErrors, locale))
    }
    wireInstantOrNull(usage.dataThrough)?.let { Supporting(stringResource(R.string.more_usage_data_through, formatUtc(it, locale))) }
    Subheading(stringResource(R.string.more_usage_breakdown))
    Choices(
        listOf(
            UsageGroupBy.AGENT to stringResource(R.string.more_usage_by_agent),
            UsageGroupBy.PROVIDER to stringResource(R.string.more_usage_by_provider),
            UsageGroupBy.MODEL to stringResource(R.string.more_usage_by_model),
            UsageGroupBy.CHANNEL to stringResource(R.string.more_usage_by_channel),
        ),
        choice.groupBy,
        onSelect = onGroupBy,
    )
    usage.breakdown.forEach { row -> ValueRow(rowName(row, names), formatMoney(row.totalCost, usage.currency, locale)) }
}

@Composable
private fun rowName(row: UsageBreakdownRow, names: Map<String, String>): String =
    if (row.isUnattributed) stringResource(R.string.more_usage_unattributed) else names[row.key] ?: row.key

/** Every cap, and for who may change them the two buttons of each; [editor] is null for who may not. */
@Composable
private fun Caps(caps: UsageCaps, editor: SpendCapStore?) {
    if (caps.policies.isEmpty()) {
        Supporting(stringResource(R.string.more_caps_none))
        return
    }
    caps.policies.forEach { policy ->
        Cap(policy, caps.windowOf(policy))
        if (editor == null) return@forEach
        if (policy.followsAgentBudget) {
            Supporting(stringResource(R.string.cap_agent_budget))
            return@forEach
        }
        val name = capName(policy)
        val change = stringResource(R.string.cap_change)
        val remove = stringResource(R.string.cap_remove)
        FlowRow(Modifier.outdented()) {
            TextButton(onClick = { editor.edit(policy) }, modifier = Modifier.semantics { contentDescription = "$change: $name" }) { Text(change) }
            TextButton(onClick = { editor.askRemove(policy) }, modifier = Modifier.semantics { contentDescription = "$remove: $name" }) { Text(remove) }
        }
    }
}

@Composable
private fun Cap(policy: UsageCapPolicy, window: UsageCapWindow?) {
    val locale = appLocale()
    val title = capTitle(policy)
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        policy.runOrigin?.let { Supporting(stringResource(runOrigin(it))) }
        if (!policy.enabled) Supporting(stringResource(R.string.more_cap_off))
        policy.maxCostMicros?.let { limit ->
            CapUse(formatMicros(limit, locale), window?.let { formatMicros(it.usedCostMicros, locale) }, window?.let { usedShare(it.usedCostMicros, limit) })
        }
        policy.maxTokens?.let { limit ->
            CapUse(
                limit = stringResource(R.string.more_tokens, formatCount(limit, locale)),
                used = window?.let { stringResource(R.string.more_tokens, formatCount(it.usedTokens, locale)) },
                share = window?.let { usedShare(it.usedTokens, limit) },
            )
        }
        if (policy.refusesEveryRun) Supporting(stringResource(R.string.more_cap_zero))
        if (window == null) {
            Supporting(stringResource(R.string.more_cap_not_reported))
        } else {
            val held = listOfNotNull(
                formatMicros(window.reservedCostMicros, locale).takeIf { window.reservedCostMicros > 0 },
                stringResource(R.string.more_tokens, formatCount(window.reservedTokens, locale)).takeIf { window.reservedTokens > 0 },
            )
            if (held.isNotEmpty()) Supporting(stringResource(R.string.more_cap_held, held.joinToString(", ")))
            wireInstantOrNull(window.windowEnd)?.let { Supporting(stringResource(R.string.more_cap_ends, formatUtc(it, locale))) }
        }
    }
}

/** When it counts over and what it covers. */
@Composable
internal fun capTitle(policy: UsageCapPolicy): String = stringResource(
    R.string.more_cap_title,
    windowName(policy.window),
    when {
        policy.agentId != null -> stringResource(R.string.more_cap_one_agent)
        policy.modelId != null -> stringResource(R.string.more_cap_model, policy.modelId.orEmpty())
        policy.providerId != null -> stringResource(R.string.more_cap_one_provider)
        policy.providerType != null -> stringResource(R.string.more_cap_provider, policy.providerType.orEmpty())
        else -> stringResource(R.string.more_cap_workspace)
    },
)

@Composable
internal fun windowName(window: String): String = when (window) {
    "hour" -> stringResource(R.string.more_window_hour)
    "day" -> stringResource(R.string.more_window_day)
    "week" -> stringResource(R.string.more_window_week)
    "month" -> stringResource(R.string.more_window_month)
    else -> stringResource(R.string.more_window_other, window)
}

/** A cap named so that it can't be taken for another: what it covers, its runs and its limits. */
@Composable
internal fun capName(policy: UsageCapPolicy): String {
    val locale = appLocale()
    return listOfNotNull(
        capTitle(policy),
        policy.runOrigin?.let { stringResource(runOrigin(it)) },
        policy.maxCostMicros?.let { formatMicros(it, locale) },
        policy.maxTokens?.let { stringResource(R.string.more_tokens, formatCount(it, locale)) },
    ).joinToString(" · ")
}

@Composable
private fun CapUse(limit: String, used: String?, share: Float?) {
    Text(
        text = if (used == null) stringResource(R.string.more_cap_limit, limit) else stringResource(R.string.more_cap_used, used, limit),
        style = MaterialTheme.typography.bodyMedium,
    )
    // The sentence above says the same, so the bar is not read out.
    if (share != null) LinearProgressIndicator(progress = { share }, modifier = Modifier.fillMaxWidth().clearAndSetSemantics {})
}

private fun runOrigin(origin: String): Int = when (origin) {
    "interactive" -> R.string.more_origin_interactive
    "proactive" -> R.string.more_origin_proactive
    "cron" -> R.string.more_origin_cron
    "workflow" -> R.string.more_origin_workflow
    "event" -> R.string.more_origin_event
    else -> R.string.more_origin_unknown
}

@Composable
private fun Quota(quota: UsageQuota) {
    val locale = appLocale()
    ValueRow(stringResource(R.string.more_usage_requests), formatCount(quota.requestsToday, locale))
    ValueRow(stringResource(R.string.more_usage_input_tokens), formatCount(quota.inputTokensToday, locale))
    ValueRow(stringResource(R.string.more_usage_output_tokens), formatCount(quota.outputTokensToday, locale))
    ValueRow(stringResource(R.string.more_usage_spent), formatMoney(quota.costToday, "USD", locale))
    if (!quota.enabled) {
        Supporting(stringResource(R.string.more_quota_off))
        return
    }
    if (quota.entries.isEmpty()) return
    Subheading(stringResource(R.string.more_quota_limits))
    quota.entries.forEachIndexed { index, entry ->
        // The server names people by an identifier only, so they are numbered rather than guessed at.
        Text(stringResource(R.string.more_quota_person, index + 1), style = MaterialTheme.typography.bodyLarge)
        ValueRow(stringResource(R.string.more_quota_hour), quotaUse(entry.hour))
        ValueRow(stringResource(R.string.more_quota_day), quotaUse(entry.day))
        ValueRow(stringResource(R.string.more_quota_week), quotaUse(entry.week))
        TechnicalDetails(entry.ref)
    }
}

@Composable
private fun quotaUse(window: QuotaWindow): String {
    val locale = appLocale()
    val used = formatCount(window.used, locale)
    // Zero means that the server sets no limit for this window.
    return if (window.limit <= 0) stringResource(R.string.more_quota_unlimited, used) else stringResource(R.string.more_quota_used, used, formatCount(window.limit, locale))
}
