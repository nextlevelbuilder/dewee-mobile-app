package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatSessionSummary
import com.nextlevelbuilder.dewee.network.ChatRelay
import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * The member's own chats in one open workspace, and every open conversation.
 *
 * The shell opens this only where the workspace's `chat` capability is exactly `on`; the app never
 * decides access itself, and the Gateway checks every call again. The workspace's
 * [com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures] owns it and calls [shutdown] when the
 * workspace closes.
 *
 * Every method is called on [scope]'s dispatcher (the main thread in the app).
 */
class ChatStore(
    private val workspaceId: String,
    private val relay: ChatRelay,
    private val drafts: ChatDraftStore,
    private val scope: CoroutineScope,
    val tools: ChatTools,
) {
    sealed interface Access {
        data object Loading : Access

        data class Offline(val requestId: String?) : Access

        /** Sign-in, membership or permission ended. */
        data class Revoked(val requestId: String?) : Access

        data class Failed(val code: String?, val requestId: String?) : Access

        data object Ready : Access
    }

    sealed interface Agents {
        data object Loading : Agents

        /** The list couldn't be read; a new chat still goes to Super Agent. */
        data class Failed(val requestId: String?) : Agents

        data class Ready(val list: AgentList) : Agents
    }

    data class State(
        val access: Access = Access.Loading,
        val sessions: List<ChatSessionSummary> = emptyList(),
        /** A failed refresh of an already shown list (the list stays visible). */
        val listFailure: ChatFailure? = null,
        val isRefreshing: Boolean = false,
        /** Session keys of the chats replying right now. */
        val running: Set<String> = emptySet(),
        /** Counts the open conversations a chat started here took over; a shown one is then looked up again. */
        val takenOver: Int = 0,
    )

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    /** The delivered file being opened from any of the chats. */
    val fileOpener = ChatFileOpener(workspaceId, tools, scope)

    private val mutableAgents = MutableStateFlow<Agents>(Agents.Loading)

    /** Who a new chat can go to. */
    val agents: StateFlow<Agents> = mutableAgents.asStateFlow()
    private var agentsJob: Job? = null

    private val conversations = linkedMapOf<String, ChatConversation>()
    private var loadGeneration = 0
    private var loaded = false

    private fun update(change: (State) -> State) {
        mutableState.value = change(mutableState.value)
    }

    // Loading

    /** Loads once per open workspace; later calls keep what is shown. */
    fun ensureLoaded() {
        if (!loaded) reload()
    }

    fun reload() {
        loaded = true
        scope.launch { load() }
    }

    /** Reads the first page of the member's own chats. */
    suspend fun load() {
        loaded = true
        loadGeneration += 1
        val generation = loadGeneration
        update { it.copy(access = Access.Loading, listFailure = null) }
        try {
            val list = relay.sessions(workspaceId, limit = SESSION_PAGE_SIZE)
            if (generation != loadGeneration) return
            update { it.copy(sessions = list.sessions, access = Access.Ready) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (generation == loadGeneration) update { it.copy(access = accessFor(e)) }
        }
    }

    /** The app is visible again: a shown list is read in place, a failed one is read again. */
    suspend fun onForeground() {
        when (state.value.access) {
            Access.Ready -> refreshSessions()
            is Access.Offline, is Access.Failed, is Access.Revoked -> load()
            Access.Loading -> Unit
        }
    }

    /** Reloads the chat list in place (refresh action, after a reply). */
    suspend fun refreshSessions() {
        if (state.value.access != Access.Ready) return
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

    /** Reads who a new chat can go to, unless that is known or being read. */
    fun loadAgents() {
        if (agents.value is Agents.Ready || agentsJob?.isActive == true) return
        mutableAgents.value = Agents.Loading
        agentsJob = scope.launch {
            mutableAgents.value = try {
                Agents.Ready(tools.readAgents())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Agents.Failed((e as? RelayError)?.requestId)
            }
        }
    }

    // Conversations

    /** An open conversation by its session key; a chat started here is registered under its local id. */
    private fun find(sessionKey: String): ChatConversation? =
        conversations[sessionKey] ?: conversations.values.firstOrNull { it.sessionKey == sessionKey }

    /**
     * The conversation of a chat, kept while the app runs so its draft, progress and stream survive
     * leaving the screen. [title] is used only when the chat is not open yet.
     */
    fun conversation(sessionKey: String, title: String = ""): ChatConversation =
        find(sessionKey) ?: register(ChatConversation(workspaceId, sessionKey, title, relay, drafts, scope, tools))

    fun conversation(session: ChatSessionSummary): ChatConversation = conversation(session.key, session.title)

    /**
     * A new chat. One that holds a sent message, typed text or files comes first, as nothing else
     * leads back to it; of several, the one that was opened here longest ago, so each is reached in
     * turn. Then an empty one is reused. It goes to [agentKey] when one is named, and otherwise to
     * whom it went before. What was written for one agent is not given to another that is named here.
     */
    fun newConversation(agentKey: String? = null): ChatConversation? {
        if (state.value.access != Access.Ready) return null
        openKeptNewChats()
        val named = agentKey?.takeIf(AgentKeys::isValid)
        val open = conversations.values.filter { chat ->
            val chosen = chat.state.value.agentKey
            named == null || chosen == null || chosen == named || !chat.isNewChatWithUnsentWork
        }
        val chat = open.firstOrNull { it.isNewChatWithUnsentWork }
            ?: open.firstOrNull { it.isUnstartedNewChat }
            ?: register(ChatConversation(workspaceId, null, "", relay, drafts, scope, tools))
        // To the end of the line.
        conversations.remove(chat.id)
        conversations[chat.id] = chat
        if (named != null) {
            // A message still shown as sent holds the agent it went to; it is handed back first.
            if (!chat.state.value.canChooseAgent) chat.dismissFailure()
            chat.chooseAgent(named)
        }
        return chat
    }

    /** A conversation by its local id: an open one, or a new chat whose text or agent was kept from an earlier run. */
    fun conversationById(id: String): ChatConversation? {
        if (state.value.access == Access.Ready) openKeptNewChats()
        return conversations[id]
    }

    /** Opens every new chat whose text or agent was kept from an earlier run of the app or workspace visit. */
    private fun openKeptNewChats() {
        drafts.newChats(workspaceId).filter { it !in conversations }.forEach {
            register(ChatConversation(workspaceId, null, "", relay, drafts, scope, tools, localId = it))
        }
    }

    private fun register(conversation: ChatConversation): ChatConversation {
        conversations[conversation.id] = conversation
        conversation.onSessionNaming = { key -> takeOver(key) }
        conversation.onSessionStarted = {
            updateRunning()
            refresh()
        }
        conversation.onTurnEnded = { refresh() }
        conversation.onRunningChanged = { updateRunning() }
        return conversation
    }

    /**
     * A new chat may be opened from the list before the Gateway named it here. It stays one chat: the
     * conversation that follows the reply takes the key, and the other one gives up what it kept there
     * first, so neither writes over the other's text.
     */
    private fun takeOver(sessionKey: String) {
        val other = conversations.remove(sessionKey) ?: return
        other.shutdown()
        update { it.copy(takenOver = it.takenOver + 1) }
    }

    private fun updateRunning() {
        val running = conversations.values.filter { it.isRunning }.mapNotNullTo(HashSet()) { it.sessionKey }
        update { it.copy(running = running) }
    }

    private fun shutdownConversations() {
        conversations.values.forEach { it.shutdown() }
        conversations.clear()
    }

    /** Stops every open stream and forgets what was shown (switch or sign-out). Late results are dropped. */
    fun shutdown() {
        loadGeneration += 1
        loaded = false
        shutdownConversations()
        agentsJob?.cancel()
        mutableAgents.value = Agents.Loading
        fileOpener.close()
        tools.fileCache.clear()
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
