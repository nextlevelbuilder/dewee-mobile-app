package com.nextlevelbuilder.dewee.ui.chat

import android.net.Uri
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.AttachmentProblem
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.StagedFile
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.ui.menuBorder
import com.nextlevelbuilder.dewee.ui.outdented
import kotlinx.coroutines.launch

@Composable
fun Composer(conversation: ChatConversation, state: ChatConversation.State, canAttach: Boolean) {
    Column(Modifier.fillMaxWidth().padding(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (state.files.isNotEmpty() || state.filesLeftOut) StagedFiles(conversation, state)
        val hint = when {
            state.files.any { it.status is StagedFile.Status.Failed } -> R.string.chat_files_blocked
            state.files.isNotEmpty() && state.draft.isBlank() -> R.string.chat_files_need_message
            else -> null
        }
        if (hint != null) {
            Text(
                stringResource(hint),
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.padding(horizontal = 8.dp).semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        // The buttons are pictures with a name, so the words keep the width at every text size.
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (canAttach) AttachButton(conversation, enabled = state.files.size < ChatFiles.MAX_UPLOADS_PER_MESSAGE)
            OutlinedTextField(
                value = state.draft,
                onValueChange = conversation::updateDraft,
                label = { Text(stringResource(R.string.chat_message_label)) },
                maxLines = 6,
                modifier = Modifier.weight(1f),
            )
            if (state.isRunning) {
                val isStopping = state.phase == ChatConversation.Phase.STOPPING
                FilledIconButton(onClick = conversation::stop, enabled = !isStopping, modifier = Modifier.besideField()) {
                    val label = stringResource(if (isStopping) R.string.chat_stopping else R.string.chat_stop)
                    Icon(painterResource(R.drawable.ic_stop), contentDescription = label)
                }
            } else {
                FilledIconButton(onClick = conversation::send, enabled = state.canSend, modifier = Modifier.besideField()) {
                    Icon(painterResource(R.drawable.ic_send), contentDescription = stringResource(R.string.chat_send))
                }
            }
        }
    }
}

/** Level with the last line of the text field, with a full touch target. */
private fun Modifier.besideField(): Modifier = padding(bottom = 4.dp).size(48.dp)

/** The system's own pickers: the app sees only what the person picks, and needs no permission. */
@Composable
private fun AttachButton(conversation: ChatConversation, enabled: Boolean) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    val onPicked: (List<Uri>) -> Unit = { uris ->
        scope.launch { conversation.attach(PickedUri.describe(context, uris)) }
    }
    val photos = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(ChatFiles.MAX_UPLOADS_PER_MESSAGE),
        onPicked,
    )
    val documents = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), onPicked)
    Box {
        IconButton(onClick = { open = true }, enabled = enabled, modifier = Modifier.besideField()) {
            Icon(painterResource(R.drawable.ic_attach), contentDescription = stringResource(R.string.chat_attach))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, border = menuBorder()) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.chat_attach_photos)) },
                onClick = {
                    open = false
                    photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.chat_attach_files)) },
                onClick = {
                    open = false
                    documents.launch(arrayOf("*/*"))
                },
            )
        }
    }
}

@Composable
private fun StagedFiles(conversation: ChatConversation, state: ChatConversation.State) {
    Column(
        Modifier.fillMaxWidth().heightIn(max = 240.dp).verticalScroll(rememberScrollState()).padding(horizontal = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (state.filesLeftOut) {
            Text(
                stringResource(R.string.chat_files_left_out, ChatFiles.MAX_UPLOADS_PER_MESSAGE),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        state.files.forEach { file -> StagedFileRow(file, conversation) }
    }
}

@Composable
private fun StagedFileRow(file: StagedFile, conversation: ChatConversation) {
    val context = LocalContext.current
    val status = file.status
    val problem = (status as? StagedFile.Status.Failed)?.problem
    Column(Modifier.fillMaxWidth()) {
        Text(file.name, style = MaterialTheme.typography.bodyMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
            Text(
                text = when (status) {
                    StagedFile.Status.Waiting -> stringResource(R.string.chat_file_waiting)
                    StagedFile.Status.Uploading -> stringResource(R.string.chat_file_uploading)
                    is StagedFile.Status.Ready ->
                        file.size?.let { Formatter.formatShortFileSize(context, it) } ?: stringResource(R.string.chat_file_ready)
                    is StagedFile.Status.Failed -> listOfNotNull(
                        stringResource(attachmentProblem(status.problem)),
                        status.requestId?.let { stringResource(R.string.state_request_id, it) },
                    ).joinToString(" ")
                },
                style = MaterialTheme.typography.bodySmall,
                color = if (problem != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
            if (problem == null) StagedButton(R.string.chat_file_remove, file.name) { conversation.removeFile(file.id) }
        }
        // A reason takes its own lines, so what can be done about it starts at their edge.
        if (problem != null) {
            FlowRow(Modifier.outdented()) {
                if (problem.canRetry) StagedButton(R.string.action_retry, file.name) { conversation.retryFile(file.id) }
                StagedButton(R.string.chat_file_remove, file.name) { conversation.removeFile(file.id) }
            }
        }
    }
}

@Composable
private fun StagedButton(@StringRes label: Int, fileName: String, onClick: () -> Unit) {
    val text = stringResource(label)
    TextButton(onClick = onClick, modifier = Modifier.semantics { contentDescription = "$text: $fileName" }) { Text(text) }
}

@StringRes
private fun attachmentProblem(problem: AttachmentProblem): Int = when (problem) {
    AttachmentProblem.TOO_LARGE -> R.string.chat_attach_too_large
    AttachmentProblem.EMPTY -> R.string.chat_attach_empty
    AttachmentProblem.UNREADABLE -> R.string.chat_attach_unreadable
    AttachmentProblem.TYPE_REFUSED -> R.string.chat_attach_type_refused
    AttachmentProblem.RATE_LIMITED -> R.string.chat_attach_rate_limited
    AttachmentProblem.OFFLINE -> R.string.chat_attach_offline
    AttachmentProblem.NOT_ALLOWED -> R.string.chat_attach_not_allowed
    AttachmentProblem.FAILED -> R.string.chat_attach_failed
}
