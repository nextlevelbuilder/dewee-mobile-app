package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

/**
 * What the Gateway says this member may use in the open workspace, read once and shared by every
 * screen. These are display hints: the Gateway checks every call again.
 */
data class WorkspaceAccess(
    val workspace: Workspace,
    val capabilities: WorkspaceCapabilities,
    /** Optional routes of this relay; all false while unknown. */
    val supports: RelaySupports,
    /** Where this server's console lives; null when unknown or it names none. */
    val consoleOrigin: String? = null,
) {
    val role: WorkspaceRole get() = workspace.memberRole

    /** The state of a [CapabilityGroup]; a group the answer does not mention is unsupported. */
    fun feature(group: String): FeatureState = capabilities.feature(group).state

    /** Usable only when the state is exactly `on`. */
    fun isOn(group: String): Boolean = capabilities.isUsable(group)
}

/**
 * One opened workspace of one signed-in account. It is closed when the person switches workspace,
 * loses access or signs out: [scope] is cancelled, so an answer that arrives later is dropped and
 * nothing of this workspace can reach the next one. Every feature store of the workspace runs its
 * reads in [scope] and lives in [WorkspaceFeatures].
 */
class WorkspaceSession internal constructor(
    access: WorkspaceAccess,
    /** Outlives this workspace but not the account, so a late retry never uses another account's sign-in. */
    private val account: CoroutineScope,
) {
    val workspaceId: String = access.workspace.id

    /** Reads and streams of this workspace; cancelled when it closes. */
    val scope: CoroutineScope = CoroutineScope(account.coroutineContext + SupervisorJob(account.coroutineContext.job))

    private val mutableAccess = MutableStateFlow(access)

    /** Follows a role or feature change without closing the workspace. */
    val access: StateFlow<WorkspaceAccess> = mutableAccess.asStateFlow()

    private val mutableRefreshes = MutableSharedFlow<Unit>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    /** Emits when the app returns to the foreground and after every confirmed write. */
    val refreshes: SharedFlow<Unit> = mutableRefreshes.asSharedFlow()

    val isOpen: Boolean get() = scope.isActive

    /** Runs [block] on every refresh until the returned job or the workspace ends. */
    fun onRefresh(within: CoroutineScope = scope, block: suspend () -> Unit): Job =
        within.launch { refreshes.collect { block() } }

    /** Asks every live reader of this workspace to read again. */
    fun requestRefresh() {
        mutableRefreshes.tryEmit(Unit)
    }

    /**
     * Runs a write the person confirmed. It finishes even when the screen, or this workspace, is
     * left meanwhile; whatever its outcome, the live state is then read again, so a result nobody
     * was waiting for still shows. The caller gets the result, or the failure, if it is still there.
     */
    suspend fun <T> confirmed(write: suspend () -> T): T = account.async {
        try {
            write()
        } finally {
            if (isOpen) requestRefresh()
        }
    }.await()

    internal fun update(access: WorkspaceAccess) {
        mutableAccess.value = access
    }

    internal fun close() {
        scope.cancel()
    }
}
