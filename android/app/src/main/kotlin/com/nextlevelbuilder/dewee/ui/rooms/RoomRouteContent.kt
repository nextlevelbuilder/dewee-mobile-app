package com.nextlevelbuilder.dewee.ui.rooms

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore

/** The screens of rooms and direct messages. */
@Composable
fun RoomRouteContent(open: WorkspaceStore.Access.Ready<WorkspaceFeatures>, route: AppRoute, navigator: ShellNavigator) {
    val access by open.session.access.collectAsStateWithLifecycle()
    // Agents are a part of rooms the workspace can have off; people still talk to each other.
    val hasAgents = access.capabilities.isUsable(CapabilityGroup.COLLAB, "agent_adapter")
    val store = open.features.rooms
    val back: () -> Unit = { navigator.back() }
    when (route) {
        AppRoute.Rooms -> RoomsScreen(store, onOpen = { navigator.open(it) }, onBack = back)
        is AppRoute.NewRoom -> NewRoomScreen(
            store,
            isDirect = route.isDirect,
            hasAgents = hasAgents && !route.isDirect,
            onCreated = { navigator.replace(route, AppRoute.Room(it)) },
            onBack = back,
        )
        is AppRoute.Room -> RoomScreen(
            store,
            roomId = route.id,
            workspaceName = access.workspace.name,
            processor = access.capabilities.aiProcessor,
            hasAgents = hasAgents,
            onOpen = { navigator.open(it) },
            onBack = back,
        )
        is AppRoute.RoomMembers -> RoomMembersScreen(
            open.session,
            store,
            roomId = route.id,
            hasAgents = hasAgents,
            onBack = back,
            // Past the room that is no longer theirs, to the list.
            onLeft = {
                navigator.back()
                navigator.back()
            },
        )
        else -> Unit
    }
}
