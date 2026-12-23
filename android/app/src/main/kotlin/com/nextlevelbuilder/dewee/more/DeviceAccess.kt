package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DeviceGrant
import com.nextlevelbuilder.dewee.core.DeviceGrantState
import com.nextlevelbuilder.dewee.core.DeviceKind
import com.nextlevelbuilder.dewee.core.WorkIds

/** What a grant allows, in terms the screen can put into words. */
sealed interface GrantAccess {
    /** Pages of a browser; [acts] is reading and acting, otherwise reading only. */
    data class Browser(val acts: Boolean, val sites: List<String>, val tabOnly: Boolean) : GrantAccess

    /** Part of a computer; [controls] is using mouse and keyboard, otherwise watching only. */
    data class Desktop(
        val controls: Boolean,
        val foreground: Boolean,
        val target: DesktopTarget,
        /** Named actions, in the server's order, and how many this build has no name for. */
        val actions: List<GrantAction>,
        val unnamedActions: Int,
    ) : GrantAccess

    /** A kind or detail this build cannot describe. It is shown as such and never guessed at. */
    data object Unknown : GrantAccess
}

sealed interface DesktopTarget {
    data object WholeDesktop : DesktopTarget

    data class App(val name: String) : DesktopTarget

    /** A folder the person picked; the server never says which. */
    data object Folder : DesktopTarget

    data object Other : DesktopTarget
}

enum class GrantAction(val wire: String) {
    SCREEN("screen.capture"),
    POINTER_MOVE("pointer.move"),
    CLICK("pointer.click"),
    SCROLL("pointer.scroll"),
    DRAG("pointer.drag"),
    TYPE("keyboard.type"),
    KEYS("keyboard.key"),
    LIST_DISPLAYS("displays.list"),
    LIST_APPS("apps.list"),
    OPEN_APPS("apps.open"),
    SWITCH_APPS("apps.focus"),
    LIST_WINDOWS("windows.list"),
    SWITCH_WINDOWS("windows.focus"),
    WAIT("observe.wait"),
    READ_CLIPBOARD("clipboard.read"),
    CHANGE_CLIPBOARD("clipboard.write"),
    LIST_FILES("files.list"),
    READ_FILES("files.read"),
    CHANGE_FILES("files.write"),
}

val DeviceGrant.describedAccess: GrantAccess
    get() = when (kind) {
        DeviceKind.BROWSER -> when (access) {
            "read" -> GrantAccess.Browser(acts = false, sites = sites, tabOnly = tabOnly)
            "control" -> GrantAccess.Browser(acts = true, sites = sites, tabOnly = tabOnly)
            else -> GrantAccess.Unknown
        }
        DeviceKind.DESKTOP -> desktopAccess()
        DeviceKind.UNKNOWN -> GrantAccess.Unknown
    }

private fun DeviceGrant.desktopAccess(): GrantAccess {
    val controls = when (mode?.access) {
        "control" -> true
        "observe" -> false
        else -> return GrantAccess.Unknown
    }
    val foreground = when (mode?.presence) {
        "foreground" -> true
        "background" -> false
        else -> return GrantAccess.Unknown
    }
    val named = actions.distinct().mapNotNull { action -> GrantAction.entries.firstOrNull { it.wire == action } }
    return GrantAccess.Desktop(controls, foreground, desktopTarget(), named, unnamedActions = actions.distinct().size - named.size)
}

private fun DeviceGrant.desktopTarget(): DesktopTarget {
    val resource = resource.orEmpty().trim()
    val app = resource.removePrefix("app:").trim()
    return when {
        resource.startsWith("desktop:") -> DesktopTarget.WholeDesktop
        resource.startsWith("app:") && app.isNotEmpty() -> DesktopTarget.App(app)
        resource.startsWith("folder:") -> DesktopTarget.Folder
        else -> DesktopTarget.Other
    }
}

/** Only access that is active now, and of a kind this build knows, is offered for revoking. */
val DeviceGrant.canBeRevoked: Boolean
    get() = state == DeviceGrantState.ACTIVE && kind != DeviceKind.UNKNOWN && WorkIds.isUuid(id)
