package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.Me
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceRelay
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

/** Remembers the workspace the person last chose, across relaunch. */
interface WorkspacePreference {
    var selectedWorkspaceId: String?
}

/** The feature stores of one open workspace; [close] stops them before the workspace is dropped. */
interface WorkspaceScoped {
    fun close()
}

/**
 * The one reader of the account, its workspaces and what the open one allows. Screens and feature
 * stores take these from here and never read them again themselves.
 *
 * A switch, a lost membership or the end of the sign-in closes the open workspace first and only
 * then shows anything else. Each of them starts a new generation, and an answer of an older
 * generation is dropped.
 *
 * Every method is called on [parent]'s dispatcher (the main thread in the app).
 */
class WorkspaceStore<F : WorkspaceScoped>(
    private val relay: WorkspaceRelay,
    private val readAccount: suspend () -> Me,
    private val preference: WorkspacePreference,
    private val parent: CoroutineScope,
    /** Every capabilities answer that is taken over: what this server knows and where data goes. */
    private val onCapabilities: (String, WorkspaceCapabilities) -> Unit = { _, _ -> },
    /** The workspaces the account belongs to, each time the list is read. */
    private val onWorkspaces: (Set<String>) -> Unit = {},
    private val open: (WorkspaceSession) -> F,
) {
    sealed interface Access<out F> {
        /** Nothing read yet for this account; the shell asks with [ensureLoaded]. */
        data object NotLoaded : Access<Nothing>

        data object Loading : Access<Nothing>

        /** The account has no workspace yet. */
        data object NoWorkspace : Access<Nothing>

        /** The workspace exists but cannot be opened (being set up, suspended, or a state this build does not know). */
        data class NotReady(val workspace: Workspace) : Access<Nothing>

        data class Failed(val problem: Problem) : Access<Nothing>

        data class Ready<F>(val session: WorkspaceSession, val features: F) : Access<F>
    }

    data class State<out F>(
        val access: Access<F> = Access.NotLoaded,
        val workspaces: List<Workspace> = emptyList(),
        /** The workspace being opened or shown, with the role and status last read. */
        val selected: Workspace? = null,
        val account: LoadState<Me> = LoadState.Loading,
        /** Name of a workspace that closed by itself because the membership ended. */
        val lostWorkspace: String? = null,
    )

    private val mutableState = MutableStateFlow(State<F>())
    val state: StateFlow<State<F>> = mutableState.asStateFlow()

    private var account = accountScope()
    private var generation = 0
    private var supports: RelaySupports? = null
    private var consoleOrigin: String? = null

    private fun accountScope() = CoroutineScope(parent.coroutineContext + SupervisorJob(parent.coroutineContext.job))

    private fun update(change: (State<F>) -> State<F>) {
        mutableState.value = change(mutableState.value)
    }

    private val ready: Access.Ready<F>? get() = state.value.access as? Access.Ready<F>

    /** Reads once per sign-in; later calls keep what is shown. */
    fun ensureLoaded() {
        if (state.value.access == Access.NotLoaded) reload()
    }

    /** Reads everything again and opens the last used workspace, or the first one that can be opened. */
    fun reload() {
        closeOpen()
        val current = ++generation
        update { it.copy(access = Access.Loading) }
        readIdentity()
        account.launch {
            try {
                val list = relay.workspaces().workspaces
                if (current == generation) choose(list, current)
            } catch (e: RelayError) {
                if (current == generation) update { it.copy(access = Access.Failed(problemOf(e))) }
            }
        }
    }

    /** Opens another workspace. Everything of the one shown now is gone before the next is read. */
    fun select(workspaceId: String) {
        val chosen = state.value.workspaces.firstOrNull { it.id == workspaceId } ?: return
        if (chosen.id == state.value.selected?.id && ready != null) return
        val current = ++generation
        closeOpen()
        update { it.copy(selected = chosen, access = Access.Loading, lostWorkspace = null) }
        account.launch { show(chosen, current) }
    }

    /** The app is visible again: roles, features and lists may have changed meanwhile. */
    fun onForeground() {
        when (state.value.access) {
            is Access.Ready -> refresh()
            is Access.Failed, is Access.NotReady, Access.NoWorkspace -> reload()
            Access.NotLoaded, Access.Loading -> Unit
        }
    }

    /**
     * Reads the workspaces and capabilities again without disturbing the open workspace, then asks
     * its stores to read again. A failure keeps what is shown: each list says so itself.
     */
    fun refresh() {
        val shown = ready ?: return reload()
        val current = generation
        readIdentity()
        shown.session.requestRefresh()
        account.launch {
            try {
                val list = relay.workspaces().workspaces
                if (current != generation) return@launch
                onWorkspaces(list.map { it.id }.toSet())
                val now = list.firstOrNull { it.id == shown.session.workspaceId }
                if (now == null || !now.isOpen) {
                    val lost = if (now == null) shown.session.access.value.workspace.name else null
                    val next = ++generation
                    closeOpen()
                    update { it.copy(access = Access.Loading, lostWorkspace = lost) }
                    choose(list, next)
                    return@launch
                }
                update { it.copy(workspaces = list, selected = now) }
                val capabilities = relay.capabilities(now.id)
                if (current != generation) return@launch
                onCapabilities(now.id, capabilities)
                shown.session.update(WorkspaceAccess(now, capabilities, supports ?: RelaySupports(), consoleOrigin))
            } catch (e: RelayError) {
                val problem = problemOf(e)
                if (current != generation || !problem.endsAccess) return@launch
                generation += 1
                closeOpen()
                update { it.copy(access = Access.Failed(problem)) }
            }
        }
    }

    /**
     * The server refused what a sign-in asked for, so what `/meta` said may no longer hold. It is read
     * again; until then the open workspace keeps what it had.
     */
    fun readMetaAgain() {
        if (ready == null) return
        supports = null
        readIdentity()
    }

    fun dismissLostWorkspace() = update { it.copy(lostWorkspace = null) }

    /**
     * The signed-in account ended or is being replaced. Synchronous: when it returns, nothing of the
     * account is held here and every read and write started for it is cancelled.
     */
    fun reset() {
        generation += 1
        closeOpen()
        account.cancel()
        account = accountScope()
        supports = null
        consoleOrigin = null
        mutableState.value = State()
    }

    private suspend fun choose(list: List<Workspace>, current: Int) {
        onWorkspaces(list.map { it.id }.toSet())
        update { it.copy(workspaces = list) }
        val saved = preference.selectedWorkspaceId
        val chosen = list.firstOrNull { it.id == saved } ?: list.firstOrNull { it.isOpen } ?: list.firstOrNull()
        if (chosen == null) {
            update { it.copy(selected = null, access = Access.NoWorkspace) }
        } else {
            show(chosen, current)
        }
    }

    private suspend fun show(chosen: Workspace, current: Int) {
        preference.selectedWorkspaceId = chosen.id
        update { it.copy(selected = chosen) }
        if (!chosen.isOpen) {
            update { it.copy(access = Access.NotReady(chosen)) }
            return
        }
        try {
            val capabilities = relay.capabilities(chosen.id)
            if (current != generation) return
            onCapabilities(chosen.id, capabilities)
            val session = WorkspaceSession(WorkspaceAccess(chosen, capabilities, supports ?: RelaySupports(), consoleOrigin), account)
            update { it.copy(access = Access.Ready(session, open(session))) }
        } catch (e: RelayError) {
            if (current == generation) update { it.copy(access = Access.Failed(problemOf(e))) }
        }
    }

    /** Who is signed in and what this relay offers. Neither holds back the workspace. */
    private fun readIdentity() {
        val scope = account
        if (state.value.account !is LoadState.Content) {
            scope.launch {
                val me = loadStateOf { readAccount() }
                if (scope === account) update { it.copy(account = me) }
            }
        }
        if (supports == null) {
            scope.launch {
                val read = try {
                    relay.meta()
                } catch (_: RelayError) {
                    // Unknown stays closed; the next refresh asks again.
                    return@launch
                }
                if (scope !== account) return@launch
                supports = read.supports
                consoleOrigin = read.consoleOrigin
                ready?.session?.let { it.update(it.access.value.copy(supports = read.supports, consoleOrigin = read.consoleOrigin)) }
            }
        }
    }

    private fun closeOpen() {
        val open = ready ?: return
        open.features.close()
        open.session.close()
        update { it.copy(access = Access.Loading) }
    }
}
