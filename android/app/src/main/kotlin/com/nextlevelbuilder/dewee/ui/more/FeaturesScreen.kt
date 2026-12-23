package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlag
import com.nextlevelbuilder.dewee.more.FeatureChange
import com.nextlevelbuilder.dewee.more.FeatureFlagsStore
import com.nextlevelbuilder.dewee.more.FeatureLimit
import com.nextlevelbuilder.dewee.more.WriteResult
import com.nextlevelbuilder.dewee.more.isOfferedTo
import com.nextlevelbuilder.dewee.more.limit
import com.nextlevelbuilder.dewee.more.toWriteResult
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DialogNote
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/**
 * The workspace's features and, for an owner or admin, the workspace's own switch of each. The
 * server's settings are shown and never changed here.
 */
@Composable
fun FeaturesScreen(session: WorkspaceSession, store: FeatureFlagsStore, onChanged: () -> Unit, onBack: () -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    MoreDetail(stringResource(R.string.more_features), onBack) {
        LiveReadView(store.flags, stringResource(R.string.more_features_empty_title), stringResource(R.string.more_features_empty_body)) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                list.flags.distinctBy { it.id }.groupBy { it.group }.forEach { (group, flags) ->
                    if (group.isNotBlank()) {
                        item(key = "group:$group") {
                            Text(
                                text = group,
                                style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp).semantics { heading() },
                            )
                        }
                    }
                    items(flags, key = { "flag:${it.id}" }) { flag ->
                        Feature(flag, list.ignoreOverrides, flag.isOfferedTo(access.role, list.ignoreOverrides)) { enabled ->
                            store.ask(flag, enabled, list.ignoreOverrides)
                        }
                        HorizontalDivider()
                    }
                }
            }
        }
    }
    ChangeDialog(store, onChanged)
}

@Composable
private fun Feature(flag: WorkspaceFeatureFlag, ignoreOverrides: Boolean, canChange: Boolean, onChoose: (Boolean?) -> Unit) {
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(featureName(flag), style = MaterialTheme.typography.bodyLarge)
            Supporting(stringResource(if (flag.effective) R.string.more_feature_is_on else R.string.more_feature_is_off))
            flag.limit(ignoreOverrides)?.let { Supporting(stringResource(limitText(it))) }
        }
        if (canChange) {
            // The marked choice is the server's. It moves only when the server confirmed a change.
            Choices(
                buildList {
                    add(null to stringResource(R.string.more_feature_follow))
                    // Turning on what the server keeps off changes nothing, so it is only shown when it is the current choice.
                    if (!flag.cappedBySystem || flag.override == true) add(true to stringResource(R.string.more_feature_on))
                    add(false to stringResource(R.string.more_feature_off))
                },
                flag.override,
                onSelect = onChoose,
            )
        }
        TechnicalDetails((listOf(flag.id) + flag.blockedBy).joinToString("\n"))
    }
}

@Composable
private fun featureName(flag: WorkspaceFeatureFlag): String = flag.description.ifBlank { stringResource(R.string.more_feature_unnamed) }

@StringRes
private fun limitText(limit: FeatureLimit): Int = when (limit) {
    FeatureLimit.STOPPED -> R.string.more_feature_stopped
    FeatureLimit.OVERRIDES_IGNORED -> R.string.more_feature_overrides_ignored
    FeatureLimit.OFF_ON_SERVER -> R.string.more_feature_capped
    FeatureLimit.NEEDS_ANOTHER -> R.string.more_feature_blocked
    FeatureLimit.UNKNOWN_SOURCE -> R.string.more_feature_unknown_source
}

@Composable
private fun ChangeDialog(store: FeatureFlagsStore, onChanged: () -> Unit) {
    val shown by store.change.collectAsStateWithLifecycle()
    // What the tabs and More offer depends on the features, so they are read again too.
    LaunchedEffect(shown?.outcome) { if (shown?.outcome == DecisionOutcome.Resolved) onChanged() }
    val change = shown ?: return
    val outcome = change.outcome
    if (outcome == null) {
        ConfirmDialog(
            title = stringResource(changeTitle(change)),
            paragraphs = listOf(
                featureName(change.flag),
                change.flag.riskNote,
                stringResource(R.string.more_feature_everyone),
            ).filter { it.isNotBlank() },
            dismissLabel = stringResource(if (change.isSending) R.string.more_close else R.string.more_feature_keep),
            onDismiss = store::dismiss,
            confirmLabel = stringResource(if (change.isSending) R.string.more_feature_saving else R.string.more_feature_change),
            canConfirm = !change.isSending,
            isDestructive = false,
            onConfirm = store::confirm,
        )
        return
    }
    val result = outcome.toWriteResult()
    ConfirmDialog(
        title = stringResource(changeResultTitle(result)),
        paragraphs = listOf(featureName(change.flag)),
        dismissLabel = stringResource(R.string.more_close),
        onDismiss = store::dismiss,
        confirmLabel = if (result == WriteResult.NOT_SENT) stringResource(R.string.action_retry) else null,
        isDestructive = false,
        note = DialogNote(stringResource(changeResultBody(result)), change.requestId),
        onConfirm = store::confirm,
    )
}

@StringRes
private fun changeTitle(change: FeatureChange): Int = when (change.enabled) {
    true -> R.string.more_feature_turn_on_title
    false -> R.string.more_feature_turn_off_title
    null -> R.string.more_feature_follow_title
}

@StringRes
private fun changeResultTitle(result: WriteResult): Int = when (result) {
    WriteResult.DONE -> R.string.more_feature_changed_title
    WriteResult.UNCONFIRMED -> R.string.more_unconfirmed_title
    WriteResult.SIGNED_OUT -> R.string.more_session_ended_title
    WriteResult.GONE, WriteResult.NOT_SENT, WriteResult.DENIED, WriteResult.REFUSED -> R.string.more_feature_not_changed_title
}

@StringRes
private fun changeResultBody(result: WriteResult): Int = when (result) {
    WriteResult.DONE -> R.string.more_feature_changed_body
    WriteResult.UNCONFIRMED -> R.string.more_feature_unconfirmed
    WriteResult.GONE -> R.string.more_feature_gone
    WriteResult.NOT_SENT -> R.string.more_not_sent
    WriteResult.SIGNED_OUT -> R.string.more_session_ended_body
    WriteResult.DENIED -> R.string.more_feature_denied
    WriteResult.REFUSED -> R.string.more_feature_refused
}
