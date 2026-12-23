package com.nextlevelbuilder.dewee.navigation

import com.nextlevelbuilder.dewee.ui.ShellTab
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * Where the person is: the tab, and the screens opened on each tab. One navigator serves the whole
 * app, so any screen, search result or deep link opens a route the same way.
 *
 * The screens belong to one workspace, except [AccountRoute]s: [enterWorkspace] drops them when
 * another one opens, and [reset] drops everything when the account ends. The place survives rotation, and process death through [save] and
 * [restore]. Called on the main thread only.
 */
class ShellNavigator {
    @Serializable
    data class Place(
        val tab: ShellTab = ShellTab.CHATS,
        val stacks: Map<ShellTab, List<AppRoute>> = emptyMap(),
        val workspaceId: String? = null,
    ) {
        /** The screens opened on [tab], oldest first; empty at the tab's own list. */
        val stack: List<AppRoute> get() = stacks[tab].orEmpty()

        val route: AppRoute? get() = stack.lastOrNull()

        /** The screen that was opened from the tab's own list, whatever was opened from it since. */
        val listedRoute: AppRoute? get() = stack.lastOrNull { tab.lists(it) }
    }

    private val mutablePlace = MutableStateFlow(Place())
    val place: StateFlow<Place> = mutablePlace.asStateFlow()

    /** Shows a tab where the person left it; choosing the current one again returns to its list. */
    fun select(tab: ShellTab) {
        val now = place.value
        mutablePlace.value = if (tab == now.tab) now.withStack(emptyList()) else now.copy(tab = tab)
    }

    /**
     * Opens [route] on the current tab, or on [tab]. A route already on top is not opened twice.
     * Returns false, changing nothing, when its identifiers are not valid.
     */
    fun open(route: AppRoute, tab: ShellTab = place.value.tab): Boolean {
        if (!route.isValid) return false
        val target = place.value.copy(tab = tab)
        mutablePlace.value = if (target.route == route) target else target.withStack((target.stack + route).takeLast(MAX_DEPTH))
        return true
    }

    /** One step back: the last screen, then the first tab. False when the system should leave the app. */
    fun back(): Boolean {
        val now = place.value
        mutablePlace.value = when {
            now.stack.isNotEmpty() -> now.withStack(now.stack.dropLast(1))
            now.tab != ShellTab.CHATS -> now.copy(tab = ShellTab.CHATS)
            else -> return false
        }
        return true
    }

    /** Swaps a screen for its lasting name, wherever it is open (a new chat that got its session key). */
    fun replace(old: AppRoute, new: AppRoute) {
        if (!new.isValid) return
        mutablePlace.update { now -> now.copy(stacks = now.stacks.mapValues { (_, stack) -> stack.map { if (it == old) new else it } }) }
    }

    /**
     * The screens of another workspace are dropped; the tab stays, and so do the person's own
     * screens, which can be open before any workspace is.
     */
    fun enterWorkspace(workspaceId: String) {
        val now = place.value
        mutablePlace.value = when (now.workspaceId) {
            workspaceId -> now
            else -> Place(now.tab, now.stacks.mapValues { (_, stack) -> stack.filter { it is AccountRoute } }, workspaceId)
        }
    }

    fun reset() {
        mutablePlace.value = Place()
    }

    fun save(): String = json.encodeToString(Place.serializer(), place.value)

    /** Returns to a saved place; one this build cannot read is ignored. */
    fun restore(saved: String) {
        val read = try {
            json.decodeFromString(Place.serializer(), saved)
        } catch (_: SerializationException) {
            return
        }
        mutablePlace.value = read.copy(stacks = read.stacks.mapValues { (_, stack) -> stack.filter { it.isValid }.takeLast(MAX_DEPTH) })
    }

    private fun Place.withStack(stack: List<AppRoute>): Place = copy(stacks = stacks + (tab to stack))

    private inline fun MutableStateFlow<Place>.update(change: (Place) -> Place) {
        value = change(value)
    }

    private companion object {
        /** Bounds what is saved with the window. */
        const val MAX_DEPTH = 20

        val json = Json { ignoreUnknownKeys = true }
    }
}

/** Whether the first screen of this tab holds a row for [route]. */
private fun ShellTab.lists(route: AppRoute): Boolean = when (this) {
    ShellTab.CHATS -> route is AppRoute.Chat
    ShellTab.INBOX -> route is AppRoute.Approval || route is AppRoute.Case
    ShellTab.TASKS -> route is AppRoute.Task || route is AppRoute.TeamTask
    ShellTab.MORE -> route is MoreRoute && route !is MoreRoute.Document || route is AccountRoute && route != AccountRoute.Licences
}
