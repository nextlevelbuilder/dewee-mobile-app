package com.nextlevelbuilder.dewee.ui

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.core.WorkspaceStatus
import com.nextlevelbuilder.dewee.more.capabilityGroup
import com.nextlevelbuilder.dewee.more.state
import com.nextlevelbuilder.dewee.navigation.AccountRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem

/** The four primary destinations, in order. */
enum class ShellTab(@StringRes val label: Int, @DrawableRes val icon: Int, val capability: String?) {
    CHATS(R.string.tab_chats, R.drawable.ic_tab_chats, CapabilityGroup.CHAT),
    INBOX(R.string.tab_inbox, R.drawable.ic_tab_inbox, CapabilityGroup.WORK),
    TASKS(R.string.tab_tasks, R.drawable.ic_tab_tasks, CapabilityGroup.WORK),
    MORE(R.string.tab_more, R.drawable.ic_tab_more, null),
}

enum class NavigationLayout { BOTTOM_BAR, RAIL }

/** Phones in portrait get a bottom bar; anything wider (tablet, foldable, landscape) a rail. */
fun navigationLayoutFor(width: WindowWidthSizeClass): NavigationLayout =
    if (width == WindowWidthSizeClass.Compact) NavigationLayout.BOTTOM_BAR else NavigationLayout.RAIL

/** Room for a list and what was opened from it, side by side. */
fun showsTwoPanes(width: WindowWidthSizeClass): Boolean = width == WindowWidthSizeClass.Expanded

/**
 * The capability group a route needs; the same rule as for a tab decides whether it is shown. Null
 * for a screen that has a state of its own or needs none.
 */
val AppRoute.capability: String?
    get() = when (this) {
        is AppRoute.Chat, is AppRoute.NewChat -> CapabilityGroup.CHAT
        is AppRoute.Run, is AppRoute.Approval, is AppRoute.Case, AppRoute.DecidedApprovals,
        is AppRoute.Task, is AppRoute.TeamTask,
        -> CapabilityGroup.WORK
        // No capability group: `/meta` says whether the server has it, and the status read the rest.
        AppRoute.Automations -> null
        AppRoute.Rooms, is AppRoute.Room, is AppRoute.NewRoom, is AppRoute.RoomMembers -> CapabilityGroup.COLLAB
        // The agents one may chat with come with chat; the agents group is about creating them.
        is AppRoute.Agent -> CapabilityGroup.CHAT
        AppRoute.NewAgent, is AppRoute.AgentTools, is AppRoute.AgentOversight -> CapabilityGroup.AGENTS
        is MoreRoute -> capabilityGroup
        is AccountRoute -> null
    }

/** Null when [route] may be shown in this workspace; otherwise the state that says why it is closed. */
fun routeGate(route: AppRoute, capabilities: WorkspaceCapabilities): FeatureState? {
    val state = if (route is MoreRoute) route.state(capabilities) else route.capability?.let { capabilities.feature(it).state }
    return state?.takeIf { it != FeatureState.ON }
}

/**
 * Whether a tab's capability group is usable in this workspace. The Gateway decides; a group the
 * answer does not mention reads as unsupported.
 */
fun tabGate(tab: ShellTab, capabilities: WorkspaceCapabilities): FeatureState? =
    tab.capability?.let { gate(it, capabilities) }

/** Null when [group] is exactly `on`; otherwise the state that says why it is closed. */
fun gate(group: String, capabilities: WorkspaceCapabilities): FeatureState? =
    capabilities.feature(group).state.takeIf { it != FeatureState.ON }

@StringRes
fun unavailableReason(state: FeatureState): Int = when (state) {
    FeatureState.OFF -> R.string.feature_reason_off
    FeatureState.SCOPE_REQUIRED -> R.string.feature_reason_scope
    FeatureState.FORBIDDEN -> R.string.feature_reason_forbidden
    FeatureState.UNSUPPORTED, FeatureState.ON -> R.string.feature_reason_unsupported
}

/** One sentence for a failed read: what happened and what the person can do. Never a server code. */
@StringRes
fun problemBody(problem: Problem): Int = when (problem) {
    is LoadState.Offline -> R.string.state_offline_body
    is LoadState.Failed -> when (problem.kind) {
        RelayErrorKind.SIGNED_OUT -> R.string.problem_signed_out
        RelayErrorKind.DENIED -> R.string.problem_denied
        RelayErrorKind.NOT_A_MEMBER -> R.string.problem_not_a_member
        RelayErrorKind.NOT_FOUND -> R.string.problem_not_found
        RelayErrorKind.UNSUPPORTED -> R.string.problem_unsupported
        RelayErrorKind.RATE_LIMITED -> R.string.problem_rate_limited
        RelayErrorKind.UNAVAILABLE -> R.string.problem_unavailable
        RelayErrorKind.CONFLICT -> R.string.problem_changed
        RelayErrorKind.INVALID, RelayErrorKind.TOO_LARGE, RelayErrorKind.MEDIA_REFUSED,
        RelayErrorKind.OUTCOME_UNKNOWN, RelayErrorKind.UNKNOWN,
        -> R.string.problem_unknown
    }
}

@StringRes
fun problemTitle(problem: Problem): Int = when (problem) {
    is LoadState.Offline -> R.string.state_offline_title
    is LoadState.Failed -> R.string.state_error_title
}

@StringRes
fun roleLabel(role: WorkspaceRole): Int = when (role) {
    WorkspaceRole.OWNER -> R.string.role_owner
    WorkspaceRole.ADMIN -> R.string.role_admin
    WorkspaceRole.MEMBER -> R.string.role_member
    WorkspaceRole.UNKNOWN -> R.string.role_unknown
}

@StringRes
fun statusLabel(workspace: Workspace): Int = when (workspace.lifecycle) {
    WorkspaceStatus.ACTIVE -> R.string.workspace_status_active
    WorkspaceStatus.NOT_READY -> R.string.workspace_status_not_ready
    WorkspaceStatus.SUSPENDED -> R.string.workspace_status_suspended
    WorkspaceStatus.UNKNOWN -> R.string.workspace_status_unknown
}

/** Why a workspace cannot be opened, and who can change that. Takes the workspace's name. */
@StringRes
fun notReadyBody(workspace: Workspace): Int = when (workspace.lifecycle) {
    WorkspaceStatus.NOT_READY -> R.string.workspace_not_ready_body
    WorkspaceStatus.SUSPENDED -> R.string.workspace_suspended_body
    WorkspaceStatus.ACTIVE, WorkspaceStatus.UNKNOWN -> R.string.workspace_unknown_body
}
