package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * A live read that depends on what the person chose: a period, a filter, a search. Another choice
 * closes the read of the last one first, so a late answer never shows under the wrong choice.
 */
class Selection<Q : Any, T>(
    private val session: WorkspaceSession,
    private val isEmpty: (T) -> Boolean = { false },
    private val read: suspend (Q) -> T,
) {
    data class Shown<Q, T>(val choice: Q, val live: LiveRead<T>)

    private val mutableShown = MutableStateFlow<Shown<Q, T>?>(null)
    val shown: StateFlow<Shown<Q, T>?> = mutableShown.asStateFlow()

    /** Shows [choice]. Choosing what is already shown reads it again. */
    fun choose(choice: Q) {
        val now = shown.value
        if (now?.choice == choice) {
            now.live.refresh()
            return
        }
        now?.live?.close()
        val live = LiveRead(session, isEmpty) { read(choice) }
        mutableShown.value = Shown(choice, live)
        live.ensureLoaded()
    }

    fun clear() {
        shown.value?.live?.close()
        mutableShown.value = null
    }
}
