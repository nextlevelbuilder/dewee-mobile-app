package com.nextlevelbuilder.dewee.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.runtime.Composable
import com.nextlevelbuilder.dewee.auth.CustomTabsBrowserLauncher
import androidx.compose.ui.platform.LocalContext
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.automation.AutomationEntry
import com.nextlevelbuilder.dewee.ui.automation.AutomationScreen
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.navigation.AccountRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.more.AccountRouteContent
import com.nextlevelbuilder.dewee.ui.more.AgentOversightScreen
import com.nextlevelbuilder.dewee.ui.more.AgentToolsScreen
import com.nextlevelbuilder.dewee.ui.more.MoreRouteContent
import com.nextlevelbuilder.dewee.ui.more.NewAgentScreen
import com.nextlevelbuilder.dewee.ui.more.MoreScreen
import com.nextlevelbuilder.dewee.ui.rooms.RoomRouteContent
import com.nextlevelbuilder.dewee.ui.rooms.RoomsNeedSignIn
import com.nextlevelbuilder.dewee.ui.rooms.RoomsScreen
import com.nextlevelbuilder.dewee.ui.theme.LocalAttentionColors
import com.nextlevelbuilder.dewee.ui.work.AgentScreen
import com.nextlevelbuilder.dewee.ui.work.ApprovalScreen
import com.nextlevelbuilder.dewee.ui.work.CaseScreen
import com.nextlevelbuilder.dewee.ui.work.DecidedApprovalsScreen
import com.nextlevelbuilder.dewee.ui.work.InboxScreen
import com.nextlevelbuilder.dewee.ui.work.RunScreen
import com.nextlevelbuilder.dewee.ui.work.TaskScreen
import com.nextlevelbuilder.dewee.ui.work.TasksScreen
import com.nextlevelbuilder.dewee.ui.work.TeamTaskScreen
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore

private typealias ShellState = WorkspaceStore.State<WorkspaceFeatures>
private typealias OpenWorkspace = WorkspaceStore.Access.Ready<WorkspaceFeatures>

/** The signed-in app: four tabs over the open workspace, and the screens opened on top of them. */
@Composable
fun AppShell(graph: AppGraph, width: WindowWidthSizeClass) {
    val state by graph.workspaces.state.collectAsStateWithLifecycle()
    val place by graph.navigator.place.collectAsStateWithLifecycle()
    LaunchedEffect(state.access) { graph.workspaces.ensureLoaded() }
    val open = state.access as? OpenWorkspace
    val showsRoute = place.route != null && (open != null || place.route is AccountRoute)
    BackHandler(enabled = place.tab != ShellTab.CHATS || showsRoute) { graph.navigator.back() }

    val waiting = open?.let { waitingInInbox(it) } ?: 0
    val body: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier.fillMaxSize()) {
            state.lostWorkspace?.let { name ->
                FailureBanner(
                    message = stringResource(if (state.workspaces.isEmpty()) R.string.workspace_lost_all else R.string.workspace_lost, name),
                    requestId = null,
                    actionLabel = null,
                    onAction = null,
                    onDismiss = graph.workspaces::dismissLostWorkspace,
                )
            }
            Panes(graph, state, place, twoPanes = showsTwoPanes(width))
        }
    }
    when (navigationLayoutFor(width)) {
        NavigationLayout.BOTTOM_BAR -> Scaffold(
            bottomBar = {
                NavigationBar {
                    ShellTab.entries.forEach { tab ->
                        NavigationBarItem(
                            selected = tab == place.tab,
                            onClick = { graph.navigator.select(tab) },
                            icon = { TabIcon(tab, waiting) },
                            label = { TabLabel(tab) },
                        )
                    }
                }
            },
        ) { padding -> body(Modifier.padding(padding).consumeWindowInsets(padding)) }
        NavigationLayout.RAIL -> Row(Modifier.fillMaxSize().safeDrawingPadding()) {
            // Scrolls, so every tab stays reachable in a short window with large text.
            NavigationRail(Modifier.fillMaxHeight().verticalScroll(rememberScrollState())) {
                ShellTab.entries.forEach { tab ->
                    NavigationRailItem(
                        selected = tab == place.tab,
                        onClick = { graph.navigator.select(tab) },
                        icon = { TabIcon(tab, waiting) },
                        label = { TabLabel(tab) },
                    )
                }
            }
            body(Modifier.weight(1f))
        }
    }
}

/** The number on the Inbox tab, read while the workspace is open even when another tab is shown. */
@Composable
private fun waitingInInbox(open: OpenWorkspace): Int {
    val access by open.session.access.collectAsStateWithLifecycle()
    val inbox = open.features.inbox.items
    val isOn = access.isOn(CapabilityGroup.WORK)
    LaunchedEffect(inbox, isOn) { if (isOn) inbox.ensureLoaded() }
    val items by inbox.state.collectAsStateWithLifecycle()
    val now by rememberNow()
    return if (isOn) (items as? LoadState.Content)?.value?.waitingForMe(now) ?: 0 else 0
}

/**
 * Tab names grow with the text size only as far as four of them fit side by side, as in Android's
 * own bottom bars; everything the tabs open grows all the way.
 */
@Composable
private fun WithTabTextSize(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(
        LocalDensity provides Density(density.density, density.fontScale.coerceAtMost(MAX_TAB_FONT_SCALE)),
        content = content,
    )
}

@Composable
private fun TabLabel(tab: ShellTab) = WithTabTextSize { Text(stringResource(tab.label), maxLines = 1) }

@Composable
private fun TabIcon(tab: ShellTab, waiting: Int) {
    val icon = @Composable { Icon(painterResource(tab.icon), contentDescription = null) }
    if (tab != ShellTab.INBOX || waiting == 0) {
        icon()
        return
    }
    val colors = LocalAttentionColors.current
    val spoken = pluralStringResource(R.plurals.tab_inbox_waiting, waiting, waiting)
    WithTabTextSize {
        BadgedBox(
            badge = {
                Badge(
                    containerColor = colors.container,
                    contentColor = colors.content,
                    // Beside the icon rather than over it: both have to be recognisable.
                    modifier = Modifier.offset(x = 8.dp, y = (-2).dp).clearAndSetSemantics { contentDescription = spoken },
                ) { Text(if (waiting > MAX_BADGE) "$MAX_BADGE+" else waiting.toString()) }
            },
        ) { icon() }
    }
}

/** The tab's own list and the screen opened from it: one at a time, or side by side where there is room. */
@Composable
private fun Panes(graph: AppGraph, state: ShellState, place: ShellNavigator.Place, twoPanes: Boolean) {
    val open = state.access as? OpenWorkspace
    // A screen about the account opens even while no workspace does.
    val route = place.route.takeIf { open != null || it is AccountRoute }
    val saved = rememberSaveableStateHolder()
    Row(Modifier.fillMaxSize()) {
        if (route == null || twoPanes) {
            val pane = if (route == null) Modifier.weight(1f) else Modifier.width(LIST_PANE_DP.dp)
            // A list keeps its scroll position while a screen is open on it, but never across workspaces.
            saved.SaveableStateProvider("${place.tab}:${open?.session?.workspaceId}") {
                CompositionLocalProvider(LocalOpenRow provides if (twoPanes) place.listedRoute else null) {
                    Column(pane.fillMaxHeight()) { TabRoot(graph, place.tab, state) }
                }
            }
        }
        if (route is AccountRoute) {
            if (twoPanes) VerticalDivider()
            Column(Modifier.weight(1f).fillMaxHeight()) { AccountRouteContent(graph, state, route) }
        } else if (open != null && route != null) {
            if (twoPanes) VerticalDivider()
            Column(Modifier.weight(1f).fillMaxHeight()) {
                key(open.session) { RouteContent(graph, open, route, (state.account as? LoadState.Content)?.value?.user?.id) }
            }
        }
    }
}

/** A tab's first screen: its list, or why there is none. */
@Composable
private fun TabRoot(graph: AppGraph, tab: ShellTab, state: ShellState) {
    if (tab == ShellTab.MORE) {
        // Always reachable: signing out and changing workspace must work whatever else does not.
        MoreScreen(graph, state)
        return
    }
    TabHeader(tab, state.selected, state.workspaces, graph.workspaces::select) {
        (state.access as? OpenWorkspace)?.let { open -> AutomationEntry(open) { graph.navigator.open(AppRoute.Automations) } }
    }
    when (val access = state.access) {
        WorkspaceStore.Access.NotLoaded, WorkspaceStore.Access.Loading -> LoadingView()
        WorkspaceStore.Access.NoWorkspace -> StatusMessage(
            title = stringResource(R.string.empty_workspaces_title),
            body = stringResource(R.string.empty_workspaces_body),
            actionLabel = stringResource(R.string.action_check_again),
            onAction = graph.workspaces::reload,
        )
        is WorkspaceStore.Access.NotReady -> StatusMessage(
            title = stringResource(R.string.workspace_not_ready_title),
            body = stringResource(notReadyBody(access.workspace), access.workspace.name),
            actionLabel = stringResource(R.string.action_check_again),
            onAction = graph.workspaces::reload,
        )
        is WorkspaceStore.Access.Failed -> ProblemMessage(access.problem, graph.workspaces::reload)
        is WorkspaceStore.Access.Ready -> key(access.session) { OpenTab(graph, tab, access) }
    }
}

@Composable
private fun OpenTab(graph: AppGraph, tab: ShellTab, open: OpenWorkspace) {
    val access by open.session.access.collectAsStateWithLifecycle()
    val closed = tabGate(tab, access.capabilities)
    // Rooms are their own capability: with chat off they are still the Chats tab.
    if (tab == ShellTab.CHATS && closed != null && access.isOn(CapabilityGroup.COLLAB)) {
        RoomsScreen(open.features.rooms, onOpen = { graph.navigator.open(it) }, onBack = null)
        return
    }
    if (tab == ShellTab.CHATS && access.capabilities.feature(CapabilityGroup.COLLAB).state == FeatureState.SCOPE_REQUIRED &&
        access.supports.collabMobile
    ) {
        val context = LocalContext.current
        RoomsNeedSignIn { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) }
    }
    if (closed != null) {
        UnavailableMessage(closed)
        return
    }
    when (tab) {
        ShellTab.CHATS -> ChatsScreen(
            open.features.chats,
            onOpen = { graph.navigator.open(it) },
            onAccessRetry = graph.workspaces::refresh,
            onRooms = if (access.isOn(CapabilityGroup.COLLAB)) ({ graph.navigator.open(AppRoute.Rooms) }) else null,
        )
        ShellTab.INBOX -> InboxScreen(open.session, open.features.inbox, onOpen = { graph.navigator.open(it) })
        ShellTab.TASKS -> TasksScreen(open.session, open.features.tasks, open.features.relay, onOpen = { graph.navigator.open(it) })
        ShellTab.MORE -> Unit
    }
}

/** Draws every [AppRoute]; the one place that maps a route to its screen. */
@Composable
private fun RouteContent(graph: AppGraph, open: OpenWorkspace, route: AppRoute, userId: String?) {
    val navigator = graph.navigator
    val access by open.session.access.collectAsStateWithLifecycle()
    val back: () -> Unit = { navigator.back() }
    val closed = routeGate(route, access.capabilities)
    if (closed != null) {
        DetailHeader(title = "", onBack = back)
        UnavailableMessage(closed)
        return
    }
    val features = open.features
    when (route) {
        is AppRoute.Chat, is AppRoute.NewChat -> {
            val context = LocalContext.current
            ChatRoute(features.chats, access.workspace.name, route, navigator) {
                graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports)
            }
        }
        is AppRoute.Run -> key(route) { RunScreen(open.session, features.relay, route.runId, onOpen = { navigator.open(it) }, back) }
        is AppRoute.Approval -> key(route) { ApprovalScreen(features, route.id, userId, navigator) }
        is AppRoute.Case -> key(route) { CaseScreen(features, route.id, navigator) }
        AppRoute.DecidedApprovals -> DecidedApprovalsScreen(features.inbox, onOpen = { navigator.open(it) }, back)
        is AppRoute.Task -> key(route) { TaskScreen(features, route.id, navigator) }
        is AppRoute.TeamTask -> key(route) { TeamTaskScreen(features, route.teamId, route.id, back) }
        AppRoute.Automations -> AutomationScreen(graph, open.session, features.automation, back)
        AppRoute.Rooms, is AppRoute.Room, is AppRoute.NewRoom, is AppRoute.RoomMembers ->
            key(route) { RoomRouteContent(open, route, navigator) }
        is AppRoute.Agent -> key(route) {
            val access by open.session.access.collectAsStateWithLifecycle()
            val context = LocalContext.current
            AgentScreen(
                open.session,
                features.relay,
                route.key,
                onOpen = { navigator.open(it) },
                onSignIn = { graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports) },
                back,
            )
        }
        AppRoute.NewAgent -> NewAgentScreen(open.session, features.agentAdmin, onOpen = { navigator.open(it) }, back)
        is AppRoute.AgentTools -> key(route) {
            AgentToolsScreen(open.session, features, route.key, onOpen = { navigator.open(it) }, back)
        }
        is AppRoute.AgentOversight -> key(route) {
            AgentOversightScreen(open.session, features.agentAdmin, route.key, onOpen = { navigator.open(it) }, back)
        }
        is MoreRoute -> MoreRouteContent(graph, open.session, features, route)
        is AccountRoute -> Unit // Drawn by AccountRouteContent, with or without a workspace.
    }
}

private const val LIST_PANE_DP = 360
private const val MAX_BADGE = 99
private const val MAX_TAB_FONT_SCALE = 1.3f
