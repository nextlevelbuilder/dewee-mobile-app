package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapWindow
import com.nextlevelbuilder.dewee.more.CapChange
import com.nextlevelbuilder.dewee.more.CapInput
import com.nextlevelbuilder.dewee.more.CapInputProblem
import com.nextlevelbuilder.dewee.more.SpendCapStore
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DialogNote
import com.nextlevelbuilder.dewee.workspace.WriteProblem

/** The form of a new or changed cap, or the question before one is removed. */
@Composable
internal fun SpendCapDialog(store: SpendCapStore) {
    val shown by store.change.collectAsStateWithLifecycle()
    val change = shown ?: return
    val note = change.problem?.let { DialogNote(stringResource(capProblem(change, it)), change.requestId) }
    val confirm = when {
        change.isSending -> R.string.more_feature_saving
        change.problem != null -> R.string.action_retry
        change.isRemoval -> R.string.cap_remove
        else -> R.string.cap_save
    }
    ConfirmDialog(
        title = stringResource(
            when {
                change.isRemoval -> R.string.cap_remove_title
                change.policy == null -> R.string.cap_add
                else -> R.string.cap_change_title
            },
        ),
        paragraphs = if (change.isRemoval) listOf(stringResource(R.string.cap_remove_body)) else emptyList(),
        dismissLabel = stringResource(if (change.problem != null || change.isSending) R.string.more_close else R.string.cap_keep),
        onDismiss = store::dismiss,
        // What can't be sent again has no button to send it.
        confirmLabel = if (change.problem != null && !change.canSend && change.inputProblem == null) null else stringResource(confirm),
        canConfirm = change.canSend,
        canDismiss = !change.isSending,
        isDestructive = change.isRemoval,
        exact = change.policy?.let { capName(it) },
        note = note,
        onConfirm = store::confirm,
        input = if (change.isRemoval) null else ({ CapForm(change, store::type) }),
    )
}

private fun capProblem(change: CapChange, problem: WriteProblem): Int = when (problem) {
    WriteProblem.UNCONFIRMED -> if (change.policy == null) R.string.cap_add_unconfirmed else R.string.cap_unconfirmed
    WriteProblem.CONFLICT -> R.string.cap_changed_meanwhile
    else -> writeProblemText(problem)
}

@Composable
private fun CapForm(change: CapChange, onInput: (CapInput) -> Unit) {
    val input = change.input
    val enabled = !change.isSending
    // What a cap counts over is set when it is made; changing it would be another cap.
    if (change.policy == null) {
        Choices(
            CapWindow.entries.map { it to windowName(it.wire) },
            input.window,
        ) { if (enabled) onInput(input.copy(window = it)) }
    }
    val problem = change.inputProblem
    OutlinedTextField(
        value = input.cost,
        onValueChange = { onInput(input.copy(cost = it)) },
        enabled = enabled,
        label = { Text(stringResource(R.string.cap_cost)) },
        isError = problem == CapInputProblem.BAD_COST,
        supportingText = if (problem == CapInputProblem.BAD_COST) ({ Text(stringResource(R.string.cap_cost_bad)) }) else null,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
        value = input.tokens,
        onValueChange = { onInput(input.copy(tokens = it)) },
        enabled = enabled,
        label = { Text(stringResource(R.string.cap_tokens)) },
        isError = problem == CapInputProblem.BAD_TOKENS,
        supportingText = if (problem == CapInputProblem.BAD_TOKENS) ({ Text(stringResource(R.string.cap_tokens_bad)) }) else null,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    if (problem == CapInputProblem.NO_LIMIT) Text(stringResource(R.string.cap_needs_limit))
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .toggleable(value = input.isOn, enabled = enabled, role = Role.Switch) { onInput(input.copy(isOn = it)) },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(R.string.cap_on), Modifier.weight(1f))
        Switch(checked = input.isOn, onCheckedChange = null, enabled = enabled)
    }
}
