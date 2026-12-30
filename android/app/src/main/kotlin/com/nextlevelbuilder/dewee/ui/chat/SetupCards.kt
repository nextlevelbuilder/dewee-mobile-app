package com.nextlevelbuilder.dewee.ui.chat

import android.net.Uri
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatSetup
import com.nextlevelbuilder.dewee.chat.PickedFile
import com.nextlevelbuilder.dewee.chat.StagedFile
import com.nextlevelbuilder.dewee.core.SessionLastRun
import com.nextlevelbuilder.dewee.core.SetupAction
import com.nextlevelbuilder.dewee.core.SetupAsk
import com.nextlevelbuilder.dewee.core.SetupRespondRequest
import com.nextlevelbuilder.dewee.core.SetupResponse
import com.nextlevelbuilder.dewee.core.SetupText
import com.nextlevelbuilder.dewee.core.RecoveryAction
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.openSafeLink
import com.nextlevelbuilder.dewee.ui.outdented
import kotlinx.coroutines.launch

/** What a person can do with a setup card. */
class SetupCardActions(
    val onRespond: (cardId: String, response: SetupResponse) -> Unit,
    val onHandOver: (cardId: String) -> Unit,
    val onAttach: (cardId: String, ask: SetupAsk.Upload, files: List<PickedFile>) -> Unit,
    val onRemoveFile: (cardId: String, fileId: Int) -> Unit,
    val onRetryFile: (cardId: String, fileId: Int) -> Unit,
    val consoleChatUrl: () -> String?,
    val canUpload: () -> Boolean,
    val onSignIn: () -> Unit,
)

/** Answers and files leave the device, so each waits for the person's agreement first. */
fun setupCardActions(conversation: ChatConversation, canUpload: () -> Boolean, onSignIn: () -> Unit) = SetupCardActions(
    onRespond = { id, response -> conversation.whenAllowed { conversation.setup.respond(id, response) } },
    onHandOver = { id -> conversation.whenAllowed { conversation.setup.handOverAgain(id) } },
    onAttach = { id, ask, files -> conversation.whenAllowed { conversation.setup.attach(id, ask, files) } },
    onRemoveFile = conversation.setup::removeFile,
    onRetryFile = { id, fileId -> conversation.whenAllowed { conversation.setup.retryFile(id, fileId) } },
    consoleChatUrl = conversation.setup::consoleChatUrl,
    canUpload = canUpload,
    onSignIn = onSignIn,
)

/** One setup card of the chat: what it asks, or what became of it. */
@Composable
fun SetupCard(card: SetupAction, setup: ChatSetup.State, chat: ChatConversation.State, actions: SetupCardActions) {
    val answer = setup.answers[card.id]
    val title = SetupText.clean(card.title, 120).orEmpty()
    val body = SetupText.clean(card.body, 1000).orEmpty()
    OutlinedCard(Modifier.fillMaxWidth().widthIn(max = CARD_WIDTH)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                title.ifEmpty { stringResource(R.string.setup_untitled) },
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.semantics { heading() },
            )
            if (body.isNotEmpty()) Text(body, style = MaterialTheme.typography.bodyMedium)
            if (card.isOpen(java.time.Instant.now())) {
                OpenCard(card, setup, answer, actions)
            } else {
                ClosedCard(card, setup, chat, actions)
            }
            answer?.let { AnswerStatus(it) }
        }
    }
}

@Composable
private fun OpenCard(card: SetupAction, setup: ChatSetup.State, answer: ChatSetup.Answer?, actions: SetupCardActions) {
    // These only show where things stand; nothing in them waits for the person.
    if (card.kind == "setup_progress" || card.kind == "handoff") return
    if (answer is ChatSetup.Answer.Console) {
        ConsoleButton(answer.url, actions)
        return
    }
    if (card.kind == "secret_request") {
        Note(R.string.setup_secret)
        ConsoleButton(actions.consoleChatUrl(), actions)
        return
    }
    // A member answers only their own open question.
    if (!setup.isManager && card.kind != "choice_request") {
        Note(R.string.setup_owner_answers)
        return
    }
    val ask = remember(card.kind, card.payload) { card.ask }
    val busy = answer == ChatSetup.Answer.Sending
    val send = { response: SetupResponse -> actions.onRespond(card.id, response) }
    when (ask) {
        is SetupAsk.Choice -> ChoiceForm(card.id, ask, busy, send)
        is SetupAsk.Command -> CommandForm(ask, busy, send)
        is SetupAsk.ConnectionTest -> TestForm(card, ask, busy, send)
        is SetupAsk.Upload -> if (actions.canUpload()) {
            UploadForm(card.id, ask, setup, busy, actions)
        } else {
            Note(R.string.setup_in_console)
            ConsoleButton(actions.consoleChatUrl(), actions)
        }
        null -> {
            Note(R.string.setup_in_console)
            ConsoleButton(actions.consoleChatUrl(), actions)
        }
    }
}

@Composable
private fun ClosedCard(card: SetupAction, setup: ChatSetup.State, chat: ChatConversation.State, actions: SetupCardActions) {
    Note(
        when (card.status) {
            SetupAction.STATUS_RESOLVED -> R.string.setup_answered
            SetupAction.STATUS_PENDING, "expired" -> R.string.setup_expired
            "cancelled" -> R.string.setup_cancelled
            "failed" -> R.string.setup_failed
            else -> R.string.setup_in_console
        },
    )
    val ask = remember(card.kind, card.payload) { card.ask }
    if (ask is SetupAsk.Choice && card.status == SetupAction.STATUS_RESOLVED) {
        val result = card.result
        val ids = (result?.get("selected") as? kotlinx.serialization.json.JsonArray).orEmpty()
            .mapNotNull { (it as? kotlinx.serialization.json.JsonPrimitive)?.content }
        val typed = SetupText.clean((result?.get("free_text") as? kotlinx.serialization.json.JsonPrimitive)?.content, 2000)
        val words = (ask.options.filter { it.id in ids }.map { it.label } + listOfNotNull(typed)).filter { it.isNotEmpty() }
        if (words.isNotEmpty()) Text(words.joinToString("\n"), style = MaterialTheme.typography.bodyLarge)
    }
    when {
        setup.handingOver == card.id -> Note(R.string.setup_handing_over)
        card.continuationOwed -> {
            Note(R.string.setup_owed)
            Button(onClick = { actions.onHandOver(card.id) }, enabled = !chat.isRunning && chat.historyLoaded) {
                Text(stringResource(R.string.setup_send_to_agent))
            }
        }
    }
}

@Composable
private fun Note(@StringRes text: Int) {
    Text(
        stringResource(text),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun ConsoleButton(url: String?, actions: SetupCardActions) {
    if (url == null) return
    val uriHandler = LocalUriHandler.current
    OutlinedButton(onClick = { openSafeLink(uriHandler, url) }) { Text(stringResource(R.string.setup_open_console)) }
}

@Composable
private fun AnswerStatus(answer: ChatSetup.Answer) {
    val (text, requestId) = when (answer) {
        ChatSetup.Answer.Sending -> R.string.setup_sending to null
        is ChatSetup.Answer.Console -> R.string.setup_secret to null
        is ChatSetup.Answer.Failed -> problemText(answer.problem) to answer.requestId
    }
    Text(
        stringResource(text),
        style = MaterialTheme.typography.bodyMedium,
        color = if (answer is ChatSetup.Answer.Failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
    )
    if (requestId != null) {
        val context = LocalContext.current
        val label = stringResource(R.string.chat_copy_request_id)
        com.nextlevelbuilder.dewee.ui.CopyButton(label, Modifier.outdented()) {
            com.nextlevelbuilder.dewee.ui.copyText(context, label, requestId)
        }
    }
}

@StringRes
private fun problemText(problem: ChatSetup.Problem): Int = when (problem) {
    ChatSetup.Problem.CHANGED -> R.string.setup_problem_changed
    ChatSetup.Problem.FORBIDDEN -> R.string.setup_problem_forbidden
    ChatSetup.Problem.SCOPE -> R.string.setup_problem_scope
    ChatSetup.Problem.GONE -> R.string.setup_problem_gone
    ChatSetup.Problem.OFF -> R.string.setup_problem_off
    ChatSetup.Problem.LIMITED -> R.string.setup_problem_limited
    ChatSetup.Problem.OFFLINE -> R.string.setup_problem_offline
    ChatSetup.Problem.REFUSED -> R.string.setup_problem_refused
    ChatSetup.Problem.UNKNOWN -> R.string.setup_problem_unknown
    ChatSetup.Problem.UNVERIFIED -> R.string.setup_problem_unverified
}

@Composable
private fun ChoiceForm(cardId: String, ask: SetupAsk.Choice, busy: Boolean, onSend: (SetupResponse) -> Unit) {
    var picked by rememberSaveable(cardId) { mutableStateOf(ask.suggested.joinToString(" ")) }
    var typed by rememberSaveable(cardId) { mutableStateOf("") }
    // An option that is no longer offered is never sent.
    val selected = ask.options.map { it.id }.filter { it in picked.split(' ') }
    Column {
        ask.options.forEach { option ->
            val isOn = option.id in selected
            val toggle = if (ask.multi) {
                Modifier.toggleable(isOn, enabled = !busy, role = Role.Checkbox) { on ->
                    picked = (if (on) selected + option.id else selected - option.id).joinToString(" ")
                }
            } else {
                // Tapping the chosen one again lets it go, so a typed answer can stand alone.
                Modifier.selectable(isOn, enabled = !busy, role = Role.RadioButton) { picked = if (isOn) "" else option.id }
            }
            Row(toggle.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                if (ask.multi) Checkbox(isOn, onCheckedChange = null) else RadioButton(isOn, onClick = null)
                Column(Modifier.padding(start = 12.dp)) {
                    Text(option.label, style = MaterialTheme.typography.bodyLarge)
                    if (option.description.isNotEmpty()) {
                        Text(
                            option.description,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
    if (ask.freeText) {
        OutlinedTextField(
            value = typed,
            onValueChange = { if (it.length <= SetupRespondRequest.MAX_FREE_TEXT) typed = it },
            label = { Text(stringResource(R.string.setup_own_answer)) },
            supportingText = { Text(stringResource(R.string.setup_no_secrets)) },
            enabled = !busy,
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
        )
    }
    Button(
        onClick = {
            val words = typed.trim().takeIf { ask.freeText && it.isNotEmpty() }
            onSend(SetupResponse(selected = selected.ifEmpty { null }, freeText = words))
        },
        enabled = !busy && (selected.isNotEmpty() || (ask.freeText && typed.isNotBlank())),
    ) { Text(stringResource(R.string.setup_send_answer)) }
}

/** The exact command, confirmed once more by name before it is allowed to run. */
@Composable
private fun CommandForm(ask: SetupAsk.Command, busy: Boolean, onSend: (SetupResponse) -> Unit) {
    var asks by rememberSaveable { mutableStateOf(false) }
    if (ask.description.isNotEmpty()) Text(ask.description, style = MaterialTheme.typography.bodyMedium)
    val label = stringResource(R.string.setup_command)
    Surface(
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        shape = MaterialTheme.shapes.small,
        modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
    ) {
        SelectionContainer {
            Text(
                ask.command.ifEmpty { stringResource(R.string.setup_command_cut) },
                style = MaterialTheme.typography.bodyMedium,
                fontFamily = FontFamily.Monospace,
                modifier = Modifier.padding(12.dp),
            )
        }
    }
    if (!ask.runnable) Note(R.string.setup_command_not_runnable)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (ask.runnable) {
            Button(onClick = { asks = true }, enabled = !busy) { Text(stringResource(R.string.setup_run_command)) }
        }
        OutlinedButton(onClick = { onSend(SetupResponse(decision = "cancel")) }, enabled = !busy) {
            Text(stringResource(R.string.setup_dont_run))
        }
    }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.setup_run_title),
            paragraphs = emptyList(),
            exact = ask.command,
            exactIsCommand = true,
            dismissLabel = stringResource(R.string.setup_not_now),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.setup_run_command),
            isDestructive = false,
            onConfirm = {
                asks = false
                onSend(SetupResponse(decision = "confirm"))
            },
        )
    }
}

@Composable
private fun TestForm(card: SetupAction, ask: SetupAsk.ConnectionTest, busy: Boolean, onSend: (SetupResponse) -> Unit) {
    Text(stringResource(R.string.setup_test_target, ask.target), style = MaterialTheme.typography.bodyMedium)
    val failed = (card.result?.get("ok") as? kotlinx.serialization.json.JsonPrimitive)?.content == "false"
    if (failed && !busy) {
        Text(
            stringResource(R.string.setup_test_failed),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.error,
        )
    }
    Button(onClick = { onSend(SetupResponse()) }, enabled = !busy) {
        Text(stringResource(if (failed) R.string.setup_test_again else R.string.setup_run_test))
    }
}

@Composable
private fun UploadForm(cardId: String, ask: SetupAsk.Upload, setup: ChatSetup.State, busy: Boolean, actions: SetupCardActions) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> ->
        scope.launch { actions.onAttach(cardId, ask, PickedUri.describe(context, uris)) }
    }
    val files = setup.files[cardId].orEmpty()
    val limit = minOf(ask.maxBytes, com.nextlevelbuilder.dewee.core.ChatFiles.MAX_UPLOAD_BYTES)
    val size = Formatter.formatShortFileSize(context, limit)
    Text(
        stringResource(if (ask.multiple) R.string.setup_upload_many else R.string.setup_upload_one, size),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    files.forEach { file ->
        val status = file.status
        Column {
            Text(file.name, style = MaterialTheme.typography.bodyMedium)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                Note(
                    when (status) {
                        StagedFile.Status.Waiting -> R.string.chat_file_waiting
                        StagedFile.Status.Uploading -> R.string.chat_file_uploading
                        is StagedFile.Status.Ready -> R.string.chat_file_ready
                        is StagedFile.Status.Failed -> R.string.chat_attach_failed
                    },
                )
                if (status is StagedFile.Status.Failed && status.problem.canRetry) {
                    FileAction(R.string.action_retry, file.name) { actions.onRetryFile(cardId, file.id) }
                }
                FileAction(R.string.chat_file_remove, file.name) { actions.onRemoveFile(cardId, file.id) }
            }
        }
    }
    if (cardId in setup.refusedPicks) {
        Text(
            stringResource(R.string.setup_upload_refused),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.error,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
    }
    val refs = files.mapNotNull { it.ref?.path }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(onClick = { picker.launch(arrayOf("*/*")) }, enabled = !busy && (ask.multiple || files.isEmpty())) {
            Text(stringResource(if (ask.multiple) R.string.setup_choose_files else R.string.setup_choose_file))
        }
        Button(onClick = { actions.onRespond(cardId, SetupResponse(files = refs)) }, enabled = !busy && refs.isNotEmpty() && refs.size == files.size) {
            Text(stringResource(R.string.setup_send_files))
        }
    }
}

@Composable
private fun FileAction(@StringRes label: Int, fileName: String, onClick: () -> Unit) {
    val text = stringResource(label)
    TextButton(onClick = onClick, modifier = Modifier.semantics { contentDescription = "$text: $fileName" }) { Text(text) }
}

/** Shown where a reply showed a card that this sign-in may not read. */
@Composable
fun SetupSignIn(onSignIn: () -> Unit) {
    var asks by rememberSaveable { mutableStateOf(false) }
    OutlinedCard(Modifier.fillMaxWidth().widthIn(max = CARD_WIDTH)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Note(R.string.setup_sign_in)
            Button(onClick = { asks = true }) { Text(stringResource(R.string.signin_button)) }
        }
    }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.more_sign_in_again_title),
            paragraphs = listOf(stringResource(R.string.more_sign_in_again_body), stringResource(R.string.more_sign_in_again_drafts)),
            dismissLabel = stringResource(R.string.more_not_now),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.signin_button),
            isDestructive = false,
            onConfirm = {
                asks = false
                onSignIn()
            },
        )
    }
}

/** How a run ended that was not seen to its end here. Nothing is done on its behalf. */
@Composable
fun RunEndNotice(end: SessionLastRun, onNewChat: () -> Unit, onDismiss: () -> Unit) {
    val text = when (end.outcome) {
        SessionLastRun.Outcome.COMPLETED -> R.string.setup_run_completed
        SessionLastRun.Outcome.CANCELLED -> R.string.setup_run_cancelled
        SessionLastRun.Outcome.FAILED -> when (end.recoveryAction) {
            RecoveryAction.RETRY -> R.string.setup_run_failed_retry
            RecoveryAction.WAIT_AND_RETRY -> R.string.setup_run_failed_wait
            RecoveryAction.START_NEW_CHAT -> R.string.chat_failure_start_new_chat
            RecoveryAction.REVIEW_PROVIDER_SETTINGS -> R.string.chat_failure_provider_settings
            RecoveryAction.CONTACT_WORKSPACE_ADMIN -> R.string.setup_run_failed_admin
            RecoveryAction.CONTINUE_IN_CHAT -> R.string.setup_run_failed_continue
            RecoveryAction.UNKNOWN -> R.string.setup_run_failed
        }
    }
    val failed = end.outcome == SessionLastRun.Outcome.FAILED
    Surface(
        color = if (failed) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.surfaceVariant,
        contentColor = if (failed) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSurfaceVariant,
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(
                stringResource(text),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
            val colors = androidx.compose.material3.ButtonDefaults.textButtonColors(contentColor = androidx.compose.material3.LocalContentColor.current)
            FlowRow(Modifier.outdented()) {
                if (failed && end.recoveryAction == RecoveryAction.START_NEW_CHAT) {
                    TextButton(onClick = onNewChat, colors = colors) { Text(stringResource(R.string.chat_new)) }
                }
                TextButton(onClick = onDismiss, colors = colors) { Text(stringResource(R.string.chat_dismiss)) }
            }
        }
    }
}

private val CARD_WIDTH = 560.dp
