package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.KnowledgeAudience
import com.nextlevelbuilder.dewee.core.NewKnowledgeDocument
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem
import com.nextlevelbuilder.dewee.workspace.writeProblemOf
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** What is written of a document that is not added yet. */
@Serializable
data class DocumentDraft(
    val title: String = "",
    val content: String = "",
    /** The chosen agent; null is the workspace's Super Agent. */
    val agentId: String? = null,
    val isShared: Boolean = false,
    /** The key of the request last sent, with what it held: the same words are sent under it again. */
    val sentKey: String? = null,
    val sent: NewKnowledgeDocument? = null,
)

data class NewDocumentState(
    val draft: DocumentDraft = DocumentDraft(),
    val isSending: Boolean = false,
    /** The title of the document the server has just confirmed. */
    val added: String? = null,
    val problem: WriteProblem? = null,
    /** A shared document was refused because this person does not manage the workspace. */
    val needsAdminForShared: Boolean = false,
    val requestId: String? = null,
) {
    val canSend: Boolean
        get() = !isSending && NewKnowledgeDocument.isWithin(draft.title.trim(), NewKnowledgeDocument.TITLE_MAX) &&
            NewKnowledgeDocument.isWithin(draft.content, NewKnowledgeDocument.CONTENT_MAX)
}

/**
 * Adding one text document to the knowledge base. What is being written is kept in [saved] under
 * its workspace, so it survives the screen and the process; the sign-in's end removes it with the
 * drafts.
 */
class NewDocumentStore(
    private val session: WorkspaceSession,
    private val relay: WorkspaceDataRelay,
    private val saved: ChatDraftStore? = null,
) {
    private val slot = ChatDraftStore.key(session.workspaceId, "${ChatDraftStore.DOCUMENT_DRAFT}\u001Fnew")
    private val mutableState = MutableStateFlow(NewDocumentState(restore()))
    val state: StateFlow<NewDocumentState> = mutableState.asStateFlow()

    fun write(draft: DocumentDraft) {
        if (state.value.isSending) return
        mutableState.value = NewDocumentState(draft)
        keep(draft)
    }

    /** Puts the confirmation away, for the next document. */
    fun done() {
        mutableState.update { if (it.added != null) NewDocumentState(it.draft) else it }
    }

    /** [agentId] is the agent shown as chosen; [mayShare] whether this person manages the workspace. */
    fun add(agentId: String, mayShare: Boolean) {
        val now = state.value
        if (!now.canSend) return
        val draft = now.draft
        val audience = if (draft.isShared && mayShare) KnowledgeAudience.SHARED else KnowledgeAudience.PERSONAL
        val document = NewKnowledgeDocument(agentId, draft.title.trim(), draft.content, audience.wire)
        val key = draft.sentKey?.takeIf { draft.sent == document }?.let(::IdempotencyKey) ?: IdempotencyKey.create()
        val asked = draft.copy(sentKey = key.value, sent = document)
        // Kept before it leaves, so a process that dies now still repeats it under the same key.
        keep(asked)
        mutableState.value = NewDocumentState(asked, isSending = true)
        session.scope.launch {
            mutableState.value = try {
                val added = session.confirmed { relay.addKnowledgeDocument(session.workspaceId, document, key) }
                keep(DocumentDraft())
                NewDocumentState(added = added.title.ifBlank { document.title })
            } catch (e: RelayError) {
                NewDocumentState(
                    draft = asked,
                    problem = writeProblemOf(e),
                    needsAdminForShared = (e as? RelayError.Server)?.reason == SHARED_NEEDS_ADMIN,
                    requestId = e.requestId,
                )
            }
        }
    }

    private fun keep(draft: DocumentDraft) {
        val empty = draft.title.isBlank() && draft.content.isBlank()
        saved?.setDraft(if (empty) "" else RelayJson.json.encodeToString(DocumentDraft.serializer(), draft), slot)
    }

    private fun restore(): DocumentDraft {
        val text = saved?.draft(slot).orEmpty()
        if (text.isEmpty()) return DocumentDraft()
        return try {
            RelayJson.json.decodeFromString(DocumentDraft.serializer(), text)
        } catch (e: IllegalArgumentException) {
            DocumentDraft()
        }
    }

    private companion object {
        const val SHARED_NEEDS_ADMIN = "shared_requires_admin"
    }
}
