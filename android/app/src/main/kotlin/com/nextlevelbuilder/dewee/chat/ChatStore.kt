package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatSessionSummary
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.network.ChatRelay
import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Remembers the workspace the person last chose, across relaunch. */
interface WorkspacePreference {
    var selectedWorkspaceId: String?
}

/**
 * The signed-in Chats section: the workspace, whether chat is allowed there, the member's own
 * chats, and every open conversation.
 *
 * Chat is shown only when the workspace's `chat` capability is exactly `on`. Any other state keeps
 * chat closed and explains why in one sentence (fail closed). The app never decides access itself;
 * the Gateway checks every call again.
 *
 * Every method is called on [scope]'s dispatcher (the main thread in the app).
 */
class ChatStore(
    private val relay: ChatRelay,
    private val drafts: ChatDraftStore,
    private val preference: WorkspacePreference,
    private val scope: CoroutineScope,
) {
    sealed interface Access {
        data object Loading : Access

        /** The account has no workspace yet. */
        data object NoWorkspace : Access

        /** The Gateway reports chat as not usable here (any state other than `on`). */
        data class Unavailable(val state: FeatureState) : Access

        data class Offline(val requestId: String?) : Access

        /** Sign-in, membership or permission ended. */
        data class Revoked(val requestId: String?) : Access

        data class Failed(val code: String?, val requestId: String?) : Access

        data object Ready : Access
    }

    data class State(
        val access: Access = Access.Loading,
        val workspaces: List<Workspace> = emptyList(),
        val workspace: Workspace? = null,
        val sessions: List<ChatSessionSummary> = emptyList(),
        /** A failed refresh of an already shown list (the list stays visible). */
        val listFailure: ChatFailure? = null,
        val isRefreshing: Boolean = false,
        /** Session keys of the chats replying right now. */
        val running: Set<String> = emptySet(),
    )

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    private val conversations = linkedMapOf<String, ChatConversation>()
    private var loadGeneration = 0
    private var loaded = false

    private fun update(change: (State) -> State) {
        mutableState.value = change(mutableState.value)
    }

    // Loading

    /** Loads once per sign-in; later calls keep what is shown. */
    fun ensureLoaded() {
        if (loaded) return
        loaded = true
        scope.launch { load() }
    }

    fun reload() {
        loaded = true
        scope.launch { load() }
    }

    /** Reads the memberships, picks the last used workspace (or the first), then its capabilities and chats. */
    suspend fun load() {
        loaded = true
        loadGeneration += 1
        val generation = loadGeneration
        update { it.copy(access = Access.Loading) }
        try {
            val list = relay.workspaces()
            if (generation != loadGeneration) return
            update { it.copy(workspaces = list.workspaces) }
            val saved = preference.selectedWorkspaceId
            val chosen = list.workspaces.firstOrNull { it.id == saved } ?: list.workspaces.firstOrNull()
            if (chosen == null) {
                update { it.copy(workspace = null, sessions = emptyList(), access = Access.NoWorkspace) }
                return
            }
            open(chosen, generation)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == loadGeneration) update { it.copy(access = accessFor(e)) }
        }
    }

    fun selectWorkspace(id: String) {
        val chosen = state.value.workspaces.firstOrNull { it.id == id } ?: return
        if (chosen.id == state.value.workspace?.id) return
        loadGeneration += 1
        val generation = loadGeneration
        scope.launch { open(chosen, generation) }
    }

    private suspend fun open(chosen: Workspace, generation: Int) {
        if (state.value.workspace?.id != chosen.id) {
            shutdownConversations()
            update { it.copy(sessions = emptyList(), running = emptySet()) }
        }
        preference.selectedWorkspaceId = chosen.id
        update { it.copy(workspace = chosen, access = Access.Loading, listFailure = null) }
        try {
            val capabilities = relay.capabilities(chosen.id)
            if (generation != loadGeneration) return
            val chat = capabilities.feature(CapabilityGroup.CHAT).state
            if (chat != FeatureState.ON) {
                update { it.copy(access = Access.Unavailable(chat)) }
                return
            }
            val list = relay.sessions(chosen.id, limit = SESSION_PAGE_SIZE)
            if (generation != loadGeneration) return
            update { it.copy(sessions = list.sessions, access = Access.Ready) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == loadGeneration) update { it.copy(access = accessFor(e)) }
        }
    }

    /** Reloads the chat list in place (refresh action, after a reply). */
    suspend fun refreshSessions() {
        val current = state.value
        val workspaceId = current.workspace?.id
        if (current.access != Access.Ready || workspaceId == null) return
        val generation = loadGeneration
        update { it.copy(isRefreshing = true) }
        try {
            val list = relay.sessions(workspaceId, limit = SESSION_PAGE_SIZE)
            if (generation != loadGeneration) return
            update { it.copy(sessions = list.sessions, listFailure = null) }
            list.sessions.forEach { session -> find(session.key)?.updateTitle(session.title) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation != loadGeneration) return
            val failure = ChatFailure.from(e, turnText = null, mayHaveLanded = false)
            if (failure.kind == ChatFailure.Kind.ACCESS_ENDED) {
                update { it.copy(access = Access.Revoked(failure.requestId)) }
            } else {
                update { it.copy(listFailure = failure) }
            }
        } finally {
            update { it.copy(isRefreshing = false) }
        }
    }

    fun refresh() {
        scope.launch { refreshSessions() }
    }

    // Conversations

    /** An open conversation by its session key; a chat started here is registered under its local id. */
    private fun find(sessionKey: String): ChatConversation? =
        conversations[sessionKey] ?: conversations.values.firstOrNull { it.sessionKey == sessionKey }

    /**
     * The conversation of a chat, kept while the app runs so its draft, progress and stream survive
     * leaving the screen. [title] is used only when the chat is not open yet.
     */
    fun conversation(sessionKey: String, title: String = ""): ChatConversation? {
        val workspaceId = state.value.workspace?.id ?: return null
        find(sessionKey)?.let { return it }
        return register(ChatConversation(workspaceId, sessionKey, title, relay, drafts, scope))
    }

    fun conversation(session: ChatSessionSummary): ChatConversation? = conversation(session.key, session.title)

    /** A new chat. The one unsent new chat is reused, so its draft is not split across copies. */
    fun newConversation(): ChatConversation? {
        val current = state.value
        val workspaceId = current.workspace?.id
        if (current.access != Access.Ready || workspaceId == null) return null
        conversations.values.firstOrNull { it.workspaceId == workspaceId && it.isUnstartedNewChat }?.let { return it }
        return register(ChatConversation(workspaceId, null, "", relay, drafts, scope))
    }

    /** An open conversation by its local id. */
    fun conversationById(id: String): ChatConversation? = conversations[id]

    private fun register(conversation: ChatConversation): ChatConversation {
        conversations[conversation.id] = conversation
        conversation.onSessionStarted = { refresh() }
        conversation.onTurnEnded = { refresh() }
        conversation.onRunningChanged = { updateRunning() }
        return conversation
    }

    private fun updateRunning() {
        val running = conversations.values.filter { it.isRunning }.mapNotNullTo(HashSet()) { it.sessionKey }
        update { it.copy(running = running) }
    }

    private fun shutdownConversations() {
        conversations.values.forEach { it.shutdown() }
        conversations.clear()
    }

    /** Stops every open stream and forgets what was shown (sign-out). Late results are dropped. */
    fun shutdown() {
        loadGeneration += 1
        loaded = false
        shutdownConversations()
        mutableState.value = State()
    }

    companion object {
        const val SESSION_PAGE_SIZE = 50

        fun accessFor(error: Throwable): Access = when (error) {
            is RelayError.SignedOut -> Access.Revoked(null)
            is RelayError.Network -> Access.Offline(error.requestId)
            is RelayError.Server -> when (error.status) {
                401, 403, 404 -> Access.Revoked(error.requestId)
                else -> Access.Failed(error.code, error.requestId)
            }
            is RelayError.Malformed -> Access.Failed("unreadable_response", error.requestId)
            else -> Access.Failed(null, null)
        }

        /**
         * Every draft is removed whenever the session ends, by the person or by the server
         * (revoked, expired), so nothing typed under one sign-in is shown to the next one on this
         * device and no unsent text stays on disk after sign-out.
         */
        fun removeAllDrafts(drafts: ChatDraftStore) {
            drafts.removeAll { true }
        }
    }
}
