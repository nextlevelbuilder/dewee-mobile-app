package com.nextlevelbuilder.dewee.ui.work

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SuggestionChip
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.chipRowSpacing
import com.nextlevelbuilder.dewee.ui.stacksPairs
import com.nextlevelbuilder.dewee.work.Attempt

/** The body of a detail screen: scrolls as one, clear of the keyboard. */
@Composable
internal fun DetailBody(content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        content = content,
    )
}

/** Text that is judged exactly as it stands: whole, selectable and, when it is a command, in a fixed width. */
@Composable
internal fun ExactText(@StringRes label: Int, value: String, isCommand: Boolean = true) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(
            text = stringResource(label),
            style = MaterialTheme.typography.titleSmall,
            modifier = Modifier.semantics { heading() },
        )
        Surface(
            color = MaterialTheme.colorScheme.surfaceVariant,
            contentColor = MaterialTheme.colorScheme.onSurface,
            shape = MaterialTheme.shapes.small,
            modifier = Modifier.fillMaxWidth(),
        ) {
            SelectionContainer(Modifier.padding(12.dp)) {
                if (isCommand) {
                    Text(value, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
                } else {
                    Text(value, style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
    }
}

/** A sentence that explains the state of the screen, announced when it changes. */
@Composable
internal fun Notice(text: String, title: String? = null) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant,
        contentColor = MaterialTheme.colorScheme.onSurface,
        shape = MaterialTheme.shapes.small,
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (title != null) Text(title, style = MaterialTheme.typography.titleSmall)
            Text(text, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

/**
 * The decision under way or its outcome. [stillOpen] is the live state: once that says the item is
 * closed, an outcome the server did not confirm is no longer worth a message of its own.
 */
@Composable
internal fun <D> DecisionStatus(attempt: Attempt<D>, stillOpen: Boolean, text: (DecisionOutcome) -> Int, onReview: () -> Unit) {
    when (val outcome = attempt.outcome) {
        null -> Row(
            modifier = Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            CircularProgressIndicator(Modifier.size(24.dp))
            Text(stringResource(R.string.decision_confirming), style = MaterialTheme.typography.bodyMedium)
        }
        DecisionOutcome.Resolved -> Notice(stringResource(text(outcome)))
        else -> if (stillOpen || outcome != DecisionOutcome.Unknown) {
            val review = when {
                outcome == DecisionOutcome.Unknown -> R.string.action_check_again
                stillOpen -> R.string.decision_review_again
                // Nothing is left to review: the facts below already say how it ended.
                else -> R.string.chat_dismiss
            }
            FailureBanner(
                message = stringResource(text(outcome)),
                requestId = attempt.requestId,
                actionLabel = stringResource(review),
                onAction = onReview,
            )
        }
    }
}

/**
 * The two ways to decide, kept apart so one is not hit for the other, and stacked when large text
 * would squeeze them. A null action is not offered.
 */
@Composable
internal fun DecisionButtons(
    @StringRes approve: Int,
    onApprove: (() -> Unit)?,
    @StringRes deny: Int,
    onDeny: (() -> Unit)?,
) {
    val buttons = @Composable { modifier: Modifier ->
        if (onApprove != null) Button(onApprove, modifier.heightIn(min = 48.dp)) { Text(stringResource(approve)) }
        if (onDeny != null) {
            OutlinedButton(
                onClick = onDeny,
                modifier = modifier.heightIn(min = 48.dp),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
            ) { Text(stringResource(deny)) }
        }
    }
    if (stacksPairs()) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(24.dp)) { buttons(Modifier.fillMaxWidth()) }
    } else {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) { buttons(Modifier) }
    }
}

/** A reason or answer of at most [max] characters, with [suggestions] to start from. */
@Composable
internal fun DecisionTextField(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    max: Int,
    placeholder: String? = null,
    suggestions: List<String> = emptyList(),
) {
    val tooLong = value.trim().length > max
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (suggestions.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(chipRowSpacing())) {
                suggestions.forEach { text ->
                    SuggestionChip(onClick = { onChange(text) }, label = { Text(text, Modifier.padding(vertical = 6.dp)) })
                }
            }
        }
        OutlinedTextField(
            value = value,
            onValueChange = onChange,
            label = { Text(label) },
            placeholder = placeholder?.let { { Text(it) } },
            isError = tooLong,
            supportingText = if (tooLong) ({ Text(stringResource(R.string.decision_too_long, max)) }) else null,
            minLines = 2,
            maxLines = 8,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
