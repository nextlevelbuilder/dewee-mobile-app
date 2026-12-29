package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

/**
 * One read of the open workspace that a screen shows: loading, empty, content, offline or refused.
 * Once started it reads again when the app returns to the foreground and after a confirmed write.
 *
 * A failed later read keeps the content and marks it, except when the failure says the access
 * ended: then the content goes. A newer read replaces one still under way, and nothing is
 * published after the workspace closed or [close] was called.
 */
class LiveRead<T>(
    private val session: WorkspaceSession,
    private val isEmpty: (T) -> Boolean = { false },
    private val read: suspend () -> T,
) {
    private val scope = CoroutineScope(session.scope.coroutineContext + SupervisorJob(session.scope.coroutineContext.job))
    private val mutableState = MutableStateFlow<LoadState<T>>(LoadState.Loading)
    val state: StateFlow<LoadState<T>> = mutableState.asStateFlow()

    private val mutableRefreshing = MutableStateFlow(false)

    /** A read is under way while something is already shown. */
    val isRefreshing: StateFlow<Boolean> = mutableRefreshing.asStateFlow()

    private var started = false
    private var running: Job? = null

    /** Starts the first read; later calls keep what is shown. */
    fun ensureLoaded() {
        if (!started) refresh()
    }

    /** Reads again now. */
    fun refresh() {
        if (!started) {
            started = true
            session.onRefresh(within = scope) { refresh() }
        }
        running?.cancel()
        val shown = mutableState.value
        // A failure or an empty answer has nothing to keep, so it shows that it is reading.
        if (shown is LoadState.Offline || shown is LoadState.Failed) mutableState.value = LoadState.Loading
        mutableRefreshing.value = shown is LoadState.Content || shown == LoadState.Empty
        running = scope.launch {
            val next = try {
                val value = read()
                if (isEmpty(value)) LoadState.Empty else LoadState.Content(value)
            } catch (e: RelayError) {
                failed(e)
            }
            ensureActive()
            mutableState.value = next
            mutableRefreshing.value = false
        }
    }

    private fun failed(error: RelayError): LoadState<T> {
        val shown = mutableState.value
        val problem = problemOf(error)
        return if (shown is LoadState.Content && !problem.endsAccess) shown.copy(problem = problem) else failedState(error)
    }

    /** Shows [value], which the server just answered to a write; a read under way would be older. */
    fun replace(value: T) {
        running?.cancel()
        mutableRefreshing.value = false
        mutableState.value = LoadState.Content(value)
    }

    fun close() {
        scope.cancel()
    }
}
