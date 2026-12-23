package com.nextlevelbuilder.dewee.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.ui.CopyButton
import com.nextlevelbuilder.dewee.ui.copyText

/** Messages that did not arrive, above a composer that holds something else. The person decides about each. */
@Composable
internal fun ReturnedMessages(state: ChatConversation.State, onUse: (String) -> Unit, onRemove: (String) -> Unit) {
    if (state.returned.isEmpty() && !state.keepsTooMany) return
    Surface(color = MaterialTheme.colorScheme.surfaceVariant, contentColor = MaterialTheme.colorScheme.onSurfaceVariant) {
        Column(
            // Bounded, so many or long messages never push the composer off the screen.
            modifier = Modifier.fillMaxWidth().heightIn(max = 200.dp).verticalScroll(rememberScrollState()).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (state.keepsTooMany) {
                Text(
                    stringResource(R.string.chat_returned_too_many),
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
            state.returned.forEach { message -> key(message.id) { ReturnedMessage(message, onUse, onRemove) } }
        }
    }
}

@Composable
private fun ReturnedMessage(message: ChatConversation.ReturnedMessage, onUse: (String) -> Unit, onRemove: (String) -> Unit) {
    val context = LocalContext.current
    val copy = stringResource(R.string.chat_copy)
    Column {
        Text(
            stringResource(if (message.mayHaveArrived) R.string.chat_returned_unsure else R.string.chat_returned),
            style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
        SelectionContainer { Text(message.text, style = MaterialTheme.typography.bodyMedium) }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = { onUse(message.id) }) { Text(stringResource(R.string.chat_returned_use)) }
            CopyButton(copy) { copyText(context, copy, message.text) }
            TextButton(onClick = { onRemove(message.id) }) { Text(stringResource(R.string.chat_file_remove)) }
        }
    }
}
