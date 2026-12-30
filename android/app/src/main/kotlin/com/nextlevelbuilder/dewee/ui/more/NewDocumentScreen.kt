package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.NewKnowledgeDocument
import com.nextlevelbuilder.dewee.more.MoreStores
import com.nextlevelbuilder.dewee.more.NewDocumentState
import com.nextlevelbuilder.dewee.more.NewDocumentStore
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.chat.ConsentDialog
import com.nextlevelbuilder.dewee.workspace.WorkspaceAccess
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem

/** One new text document: a title, the text, the agent it is for and who else may use it. */
@Composable
fun NewDocumentScreen(session: WorkspaceSession, stores: MoreStores, consent: AiConsentStore, onBack: () -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    val state by stores.newDocument.state.collectAsStateWithLifecycle()
    LaunchedEffect(stores) { stores.agents.ensureLoaded() }
    MoreDetail(stringResource(R.string.document_add), onBack) {
        val added = state.added
        if (added != null) {
            ScrollingText {
                Status(stringResource(R.string.document_added, added))
                Button(onClick = { stores.newDocument.done(); onBack() }) { Text(stringResource(R.string.document_back)) }
                TextButton(onClick = stores.newDocument::done) { Text(stringResource(R.string.document_add_another)) }
            }
            return@MoreDetail
        }
        LiveReadView(stores.agents, stringResource(R.string.document_add), stringResource(R.string.document_no_agent)) { agents ->
            DocumentForm(stores.newDocument, state, agents, access, consent)
        }
    }
}

@Composable
private fun DocumentForm(
    store: NewDocumentStore,
    state: NewDocumentState,
    agents: AgentList,
    access: WorkspaceAccess,
    consent: AiConsentStore,
) {
    val mayShare = access.role.canManageWorkspace
    var asksConsent by rememberSaveable { mutableStateOf(false) }
    val draft = state.draft
    // An agent that is gone falls back to the Super Agent, shown as chosen before anything is sent.
    val agent = agents.agents.firstOrNull { it.id == draft.agentId }
        ?: agents.agents.firstOrNull { it.key == agents.superAgentKey }
        ?: agents.agents.first()
    val isShared = draft.isShared && mayShare
    ScrollingText {
        OutlinedTextField(
            value = draft.title,
            onValueChange = { store.write(draft.copy(title = it)) },
            enabled = !state.isSending,
            label = { Text(stringResource(R.string.document_title_label)) },
            isError = draft.title.isNotEmpty() && !NewKnowledgeDocument.isWithin(draft.title.trim(), NewKnowledgeDocument.TITLE_MAX),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            modifier = Modifier.fillMaxWidth(),
        )
        val tooLong = draft.content.codePointCount(0, draft.content.length) > NewKnowledgeDocument.CONTENT_MAX
        OutlinedTextField(
            value = draft.content,
            onValueChange = { store.write(draft.copy(content = it)) },
            enabled = !state.isSending,
            label = { Text(stringResource(R.string.document_text_label)) },
            isError = tooLong,
            supportingText = if (tooLong) ({ Text(stringResource(R.string.document_too_long)) }) else null,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            minLines = 6,
            maxLines = 16,
            modifier = Modifier.fillMaxWidth(),
        )
        Subheading(stringResource(R.string.document_agent))
        Choices(
            agents.agents.map { it.id to it.name.ifBlank { it.key } },
            agent.id,
        ) { if (!state.isSending) store.write(draft.copy(agentId = it)) }
        if (mayShare) {
            Subheading(stringResource(R.string.document_audience))
            Choices(
                listOf(
                    false to stringResource(R.string.document_personal),
                    true to stringResource(R.string.document_shared),
                ),
                isShared,
            ) { if (!state.isSending) store.write(draft.copy(isShared = it)) }
        }
        Supporting(stringResource(if (isShared) R.string.document_shared_body else R.string.document_personal_body))
        state.problem?.let {
            FailureBanner(stringResource(documentProblem(it, state.needsAdminForShared)), state.requestId, actionLabel = null, onAction = null)
        }
        if (state.isSending) Busy(stringResource(R.string.write_busy))
        // The text goes to the workspace's AI model to be searched, so the person agrees first.
        val add = {
            if (consent.isAllowed(access.workspace.id)) store.add(agent.id, mayShare) else asksConsent = true
        }
        Button(onClick = add, enabled = state.canSend) {
            Text(stringResource(if (state.problem?.canRetry == true) R.string.action_retry else R.string.document_save))
        }
    }
    if (asksConsent) {
        ConsentDialog(
            request = ChatConversation.ConsentRequest.FILES,
            processor = access.capabilities.aiProcessor,
            workspaceName = access.workspace.name,
            mentionsFiles = false,
            onAllow = {
                asksConsent = false
                consent.setAllowed(access.workspace.id, true)
                store.add(agent.id, mayShare)
            },
            onDecline = { asksConsent = false },
        )
    }
}

private fun documentProblem(problem: WriteProblem, needsAdminForShared: Boolean): Int = when {
    needsAdminForShared -> R.string.document_shared_needs_admin
    problem == WriteProblem.DENIED -> R.string.document_denied
    problem == WriteProblem.GONE -> R.string.document_agent_gone
    problem == WriteProblem.CONFLICT -> R.string.document_still_adding
    else -> writeProblemText(problem)
}
