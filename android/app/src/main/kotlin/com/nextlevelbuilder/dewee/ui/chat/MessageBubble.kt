package com.nextlevelbuilder.dewee.ui.chat

import android.text.format.Formatter
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatFileOpener
import com.nextlevelbuilder.dewee.core.ChatFileRef
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.MarkdownCallout
import com.nextlevelbuilder.dewee.ui.MarkdownText
import com.nextlevelbuilder.dewee.ui.calloutName
import com.nextlevelbuilder.dewee.ui.copyText
import com.nextlevelbuilder.dewee.ui.hasSpoiler
import com.nextlevelbuilder.dewee.ui.markdownLinks
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.ui.outdentedEnd

/** What a message can do beside being read. */
class MessageActions(
    val onLink: (label: String, address: String) -> Unit,
    val onQuote: (ChatMessage) -> Unit,
    val onReport: (ChatMessage) -> Unit,
    val onOpenFile: (ChatFileRef, toSave: Boolean) -> Unit,
    val onCancelFile: () -> Unit,
)

@Composable
fun MessageBubble(
    message: ChatMessage,
    agentName: String,
    activity: ChatConversation.Activity,
    canOpenFiles: Boolean,
    opening: ChatFileOpener.State,
    actions: MessageActions,
) {
    val isUser = message.role == ChatMessage.Role.USER
    val isStreaming = message.delivery == ChatMessage.Delivery.STREAMING
    val status = when (message.delivery) {
        ChatMessage.Delivery.STOPPED -> stringResource(R.string.chat_stopped)
        ChatMessage.Delivery.NOT_CONFIRMED -> stringResource(R.string.chat_not_confirmed)
        ChatMessage.Delivery.NOT_SENT -> stringResource(R.string.chat_not_sent)
        else -> null
    }
    // Words still arriving can hold a signed file address; it is a key to the file, never shown.
    val text = if (isStreaming && message.content.isEmpty()) {
        stringResource(activityText(activity))
    } else {
        remember(message.content) { ChatFiles.withoutFileTokens(message.content) }
    }
    val hasWords = message.content.isNotBlank()
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = if (isUser) Alignment.End else Alignment.Start,
    ) {
        // Replies are Markdown; the person's own text is shown as typed.
        if (isUser) UserText(message, text, status, actions) else AgentText(text, agentName, status, actions)
        if (status != null) {
            Text(
                text = status,
                style = MaterialTheme.typography.labelMedium,
                color = if (message.delivery == ChatMessage.Delivery.STOPPED) {
                    MaterialTheme.colorScheme.onSurfaceVariant
                } else {
                    MaterialTheme.colorScheme.error
                },
                // Spoken with the message itself.
                modifier = Modifier.padding(top = 4.dp).clearAndSetSemantics {},
            )
        }
        // A person's own file opens again only while the server kept a copy; otherwise it is named only.
        message.attachments.forEach { file ->
            val ref = file.openable?.takeIf { canOpenFiles }
            if (ref == null) {
                FileCard(file.safeFileName, file.size)
            } else {
                FileCard(ref.safeFileName, ref.size) { FileButtons(ref, true, opening, actions) }
            }
        }
        message.files.forEach { ref ->
            FileCard(ref.safeFileName, ref.size) { FileButtons(ref, canOpenFiles, opening, actions) }
        }
        // Every answer can be reported, also one that was stopped half way or holds only a file.
        if (!isUser && !isStreaming && (hasWords || message.files.isNotEmpty())) {
            val context = LocalContext.current
            val copyLabel = stringResource(R.string.chat_copy)
            val reportLabel = stringResource(R.string.chat_report_answer)
            FlowRow(Modifier.outdented()) {
                if (hasWords) {
                    TextButton(onClick = { copyText(context, copyLabel, MarkdownBlock.plainText(text)) }) { Text(copyLabel) }
                    TextButton(onClick = { actions.onQuote(message) }) { Text(stringResource(R.string.chat_quote)) }
                }
                TextButton(onClick = { actions.onReport(message) }) { Text(reportLabel) }
            }
        }
    }
}

@Composable
private fun UserText(message: ChatMessage, text: String, status: String?, actions: MessageActions) {
    val context = LocalContext.current
    val copyLabel = stringResource(R.string.chat_copy)
    val quoteLabel = stringResource(R.string.chat_quote)
    val spoken = listOfNotNull("${stringResource(R.string.chat_you)}: $text", status).joinToString(". ")
    Surface(
        color = MaterialTheme.colorScheme.primaryContainer,
        contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
        shape = MaterialTheme.shapes.large,
        modifier = Modifier.widthIn(max = BUBBLE_WIDTH).semantics(mergeDescendants = true) {
            contentDescription = spoken
        },
    ) {
        Text(
            text,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier.padding(12.dp).clearAndSetSemantics {},
        )
    }
    FlowRow(Modifier.outdentedEnd()) {
        TextButton(onClick = { copyText(context, copyLabel, text) }) { Text(copyLabel) }
        // A message that did not go out, or may not have, can come back to the composer, so it is not quoted.
        if (message.delivery != ChatMessage.Delivery.NOT_CONFIRMED && message.delivery != ChatMessage.Delivery.NOT_SENT) {
            TextButton(onClick = { actions.onQuote(message) }) { Text(quoteLabel) }
        }
    }
}

/** An answer is read as one passage, so its links, code and covered words are offered as actions. */
@Composable
private fun AgentText(text: String, agentName: String, status: String?, actions: MessageActions) {
    if (text.isBlank()) return
    val context = LocalContext.current
    var revealed by rememberSaveable { mutableStateOf(false) }
    val blocks = remember(text) { MarkdownBlock.split(text) }
    val callouts = MarkdownCallout.entries.associateWith { stringResource(calloutName(it)) }
    val hidden = stringResource(R.string.chat_hidden_text)
    val spokenText = remember(blocks, revealed, callouts, hidden) {
        MarkdownBlock.plainText(blocks, if (revealed) null else hidden, callouts::get)
    }
    val links = remember(blocks, revealed) { markdownLinks(blocks, revealed) }
    val codes = remember(blocks) { MarkdownBlock.codeBlocks(blocks) }
    val covers = remember(blocks) { hasSpoiler(blocks) }
    val copyCodeLabel = stringResource(R.string.chat_copy_code)
    val revealLabel = stringResource(R.string.chat_reveal)
    val messageActions = buildList {
        if (covers && !revealed) add(CustomAccessibilityAction(revealLabel) { revealed = true; true })
        links.forEach { (label, address) ->
            add(CustomAccessibilityAction(stringResource(R.string.chat_open_link, label)) { actions.onLink(label, address); true })
        }
        codes.forEach { code ->
            add(
                CustomAccessibilityAction(code.language?.let { "$copyCodeLabel: $it" } ?: copyCodeLabel) {
                    copyText(context, copyCodeLabel, code.code)
                    true
                },
            )
        }
    }
    val spoken = listOfNotNull("$agentName: $spokenText", status).joinToString(". ")
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant,
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
        shape = MaterialTheme.shapes.large,
        modifier = Modifier.widthIn(max = BUBBLE_WIDTH).clearAndSetSemantics {
            contentDescription = spoken
            if (messageActions.isNotEmpty()) customActions = messageActions
        },
    ) {
        MarkdownText(blocks, actions.onLink, Modifier.padding(12.dp), revealed, onReveal = { revealed = true })
    }
}

@Composable
private fun FileCard(name: String, size: Long?, content: (@Composable () -> Unit)? = null) {
    val context = LocalContext.current
    OutlinedCard(Modifier.padding(top = 4.dp).widthIn(max = BUBBLE_WIDTH)) {
        // The buttons bring their own room at the bottom.
        Column(Modifier.padding(start = 12.dp, end = 12.dp, top = 8.dp, bottom = if (content == null) 8.dp else 0.dp)) {
            Text(name, style = MaterialTheme.typography.bodyMedium)
            if (size != null) {
                Text(
                    Formatter.formatShortFileSize(context, size),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (content != null) FlowRow { content() }
        }
    }
}

@Composable
private fun FileButtons(ref: ChatFileRef, canOpenFiles: Boolean, opening: ChatFileOpener.State, actions: MessageActions) {
    when {
        (opening as? ChatFileOpener.State.Loading)?.ref == ref ->
            FileButton(R.string.chat_file_cancel, ref.safeFileName, actions.onCancelFile)
        canOpenFiles && ref.openablePath != null -> {
            FileButton(R.string.chat_file_open, ref.safeFileName) { actions.onOpenFile(ref, false) }
            FileButton(R.string.chat_file_save, ref.safeFileName) { actions.onOpenFile(ref, true) }
        }
        else -> Text(
            stringResource(R.string.chat_file_unavailable),
            style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.padding(vertical = 8.dp),
        )
    }
}

/** The label is short on screen and names the file to TalkBack. */
@Composable
private fun FileButton(label: Int, fileName: String, onClick: () -> Unit) {
    val text = stringResource(label)
    TextButton(onClick = onClick, modifier = Modifier.outdented().semantics { contentDescription = "$text: $fileName" }) { Text(text) }
}

private val BUBBLE_WIDTH = 560.dp
