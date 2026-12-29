package com.nextlevelbuilder.dewee.ui.chat

import android.os.Build
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.BuildConfig
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.AiProcessor
import com.nextlevelbuilder.dewee.chat.AnswerReport
import com.nextlevelbuilder.dewee.chat.ChatAgent
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.core.MarkdownInline
import com.nextlevelbuilder.dewee.more.WebLinks
import com.nextlevelbuilder.dewee.ui.copyText
import com.nextlevelbuilder.dewee.ui.openSafeLink
import com.nextlevelbuilder.dewee.ui.outdented

/** Asked once per workspace, before anything the person typed or picked leaves the device. */
@Composable
fun ConsentDialog(
    request: ChatConversation.ConsentRequest,
    workspaceName: String,
    mentionsFiles: Boolean,
    processor: AiProcessor?,
    onAllow: () -> Unit,
    onDecline: () -> Unit,
) {
    val uriHandler = LocalUriHandler.current
    AlertDialog(
        onDismissRequest = onDecline,
        title = { Text(stringResource(R.string.chat_consent_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.chat_consent_workspace, workspaceName), style = MaterialTheme.typography.titleSmall)
                Text(stringResource(R.string.chat_consent_body))
                if (processor != null) Text(stringResource(R.string.chat_consent_processor, processor.name))
                if (processor != null && processor.fallbackNames.isNotEmpty()) {
                    Text(stringResource(R.string.chat_consent_processor_fallback, processor.fallbackNames.joinToString(", ")))
                }
                if (processor?.otherProviders == true) Text(stringResource(R.string.chat_consent_processor_others))
                if (mentionsFiles) Text(stringResource(R.string.chat_consent_files))
                Text(stringResource(R.string.chat_consent_change))
                TextButton(onClick = { openSafeLink(uriHandler, WebLinks.PRIVACY) }, modifier = Modifier.outdented()) { Text(stringResource(R.string.chat_consent_privacy)) }
            }
        },
        confirmButton = {
            Button(onClick = onAllow) {
                Text(
                    stringResource(
                        when (request) {
                            ChatConversation.ConsentRequest.MESSAGE -> R.string.chat_consent_allow_send
                            ChatConversation.ConsentRequest.FILES -> R.string.chat_consent_allow
                            ChatConversation.ConsentRequest.ANSWER -> R.string.chat_consent_allow_send
                        },
                    ),
                )
            }
        },
        dismissButton = { TextButton(onClick = onDecline) { Text(stringResource(R.string.chat_consent_not_now)) } },
    )
}

/**
 * What a tapped link in untrusted text does: it opens in the browser, but when its words name
 * another site the person is asked first. Draws that question itself.
 */
@Composable
fun rememberLinkOpener(): (label: String, address: String) -> Unit {
    val uriHandler = LocalUriHandler.current
    var questioned by rememberSaveable { mutableStateOf<String?>(null) }
    questioned?.let { address ->
        LinkDialog(address, onOpen = { openSafeLink(uriHandler, address) }, onClose = { questioned = null })
    }
    return { label, address ->
        if (MarkdownInline.isMisleading(label, address)) questioned = address else openSafeLink(uriHandler, address)
    }
}

/** A link whose words name another site: the person sees where it really goes before it opens. */
@Composable
private fun LinkDialog(address: String, onOpen: () -> Unit, onClose: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.chat_link_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.chat_link_body))
                Text(MarkdownInline.host(address).orEmpty(), style = MaterialTheme.typography.titleMedium)
                SelectionContainer { Text(address, style = MaterialTheme.typography.bodySmall) }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                onClose()
                onOpen()
            }) { Text(stringResource(R.string.chat_link_open)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.chat_cancel)) } },
    )
}

/** Who a new chat goes to. It can be changed until the first message is sent. */
@Composable
fun AgentChoice(
    chosen: String?,
    chosenName: String,
    agents: ChatStore.Agents,
    onChoose: (String?) -> Unit,
    onReload: () -> Unit,
) {
    var open by rememberSaveable { mutableStateOf(false) }
    FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(R.string.chat_to_agent, chosenName), style = MaterialTheme.typography.bodyMedium)
        TextButton(onClick = { open = true }, modifier = Modifier.outdented()) { Text(stringResource(R.string.chat_change_agent)) }
    }
    if (!open) return
    AlertDialog(
        onDismissRequest = { open = false },
        title = { Text(stringResource(R.string.chat_choose_agent)) },
        text = {
            LazyColumn(Modifier.heightIn(max = 400.dp).selectableGroup()) {
                item {
                    ChoiceRow(stringResource(R.string.chat_agent), selected = chosen == null) {
                        onChoose(null)
                        open = false
                    }
                }
                when (agents) {
                    ChatStore.Agents.Loading -> item { CircularProgressIndicator(Modifier.padding(12.dp)) }
                    is ChatStore.Agents.Failed -> item {
                        Column(Modifier.padding(vertical = 8.dp)) {
                            Text(stringResource(R.string.chat_agents_failed))
                            agents.requestId?.let {
                                SelectionContainer {
                                    Text(stringResource(R.string.state_request_id, it), style = MaterialTheme.typography.bodySmall)
                                }
                            }
                            TextButton(onClick = onReload) { Text(stringResource(R.string.action_retry)) }
                        }
                    }
                    is ChatStore.Agents.Ready -> items(ChatAgent.choices(agents), key = { it.key }) { agent ->
                        ChoiceRow(agent.name.ifBlank { agent.key }, selected = chosen == agent.key) {
                            onChoose(agent.key)
                            open = false
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { open = false }) { Text(stringResource(R.string.chat_cancel)) } },
    )
}

/**
 * Reports one agent answer. The report is written here, shown exactly as it will be, copied, and
 * then pasted by the person into the published support page; the page's address carries none of it.
 */
@Composable
fun ReportDialog(answer: String, onClose: () -> Unit) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    var reason by rememberSaveable { mutableStateOf<AnswerReport.Reason?>(null) }
    var note by rememberSaveable { mutableStateOf("") }
    var includeAnswer by rememberSaveable { mutableStateOf(false) }
    var includeApp by rememberSaveable { mutableStateOf(false) }
    val report = AnswerReport(answer, reason, note, includeAnswer, includeApp)
    val heading = stringResource(R.string.chat_report_heading)
    val preview = report.text(
        AnswerReport.Labels(
            heading = heading,
            reason = stringResource(R.string.chat_report_reason, reason?.let { stringResource(reasonText(it)) } ?: "…"),
            note = stringResource(R.string.chat_report_note_label),
            answer = stringResource(R.string.chat_report_answer_label),
            appDetails = stringResource(R.string.chat_report_app_details, BuildConfig.VERSION_NAME, Build.VERSION.RELEASE),
        ),
    )
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.chat_report_answer)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.chat_report_question), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                Column(Modifier.selectableGroup()) {
                    AnswerReport.Reason.entries.forEach { entry ->
                        ChoiceRow(stringResource(reasonText(entry)), selected = reason == entry) { reason = entry }
                    }
                }
                OutlinedTextField(
                    value = note,
                    onValueChange = { note = it.take(AnswerReport.NOTE_MAX) },
                    label = { Text(stringResource(R.string.chat_report_note_hint)) },
                    maxLines = 5,
                    modifier = Modifier.fillMaxWidth(),
                )
                CheckRow(stringResource(R.string.chat_report_include_answer), includeAnswer) { includeAnswer = it }
                CheckRow(stringResource(R.string.chat_report_include_app), includeApp) { includeApp = it }
                Text(stringResource(R.string.chat_report_preview), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                Surface(color = MaterialTheme.colorScheme.surfaceVariant, shape = MaterialTheme.shapes.small, modifier = Modifier.fillMaxWidth()) {
                    Text(preview, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(12.dp))
                }
                Text(stringResource(R.string.chat_report_how, WebLinks.SUPPORT), style = MaterialTheme.typography.bodySmall)
            }
        },
        confirmButton = {
            Button(
                enabled = report.isReady,
                onClick = {
                    copyText(context, heading, preview)
                    // Without a browser the dialog stays: it names the page, and the report is copied.
                    if (openSafeLink(uriHandler, WebLinks.SUPPORT)) onClose()
                },
            ) { Text(stringResource(R.string.chat_report_send)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.chat_cancel)) } },
    )
}

@Composable
private fun ChoiceRow(text: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(selected, role = Role.RadioButton, onClick = onSelect),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        RadioButton(selected = selected, onClick = null)
        Text(text, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun CheckRow(text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(checked, role = Role.Checkbox, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Checkbox(checked = checked, onCheckedChange = null)
        Text(text, style = MaterialTheme.typography.bodyMedium)
    }
}

@StringRes
private fun reasonText(reason: AnswerReport.Reason): Int = when (reason) {
    AnswerReport.Reason.HARMFUL -> R.string.chat_report_harmful
    AnswerReport.Reason.WRONG -> R.string.chat_report_wrong
    AnswerReport.Reason.PRIVATE -> R.string.chat_report_private
    AnswerReport.Reason.OTHER -> R.string.chat_report_other
}
