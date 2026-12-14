package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.network.RelayError
import kotlinx.coroutines.launch

/** The first workspace and what its Gateway allows; workspace switching arrives with chat (M1). */
data class WorkspaceHome(val workspace: Workspace, val capabilities: WorkspaceCapabilities)

private suspend fun loadHome(graph: AppGraph): LoadState<WorkspaceHome> = try {
    val first = graph.relay.workspaces().workspaces.firstOrNull()
    if (first == null) {
        LoadState.Empty
    } else {
        LoadState.Content(WorkspaceHome(first, graph.relay.capabilities(first.id)))
    }
} catch (e: RelayError) {
    loadStateOf(Result.failure(e)) { false }
}

@Composable
fun AppShell(graph: AppGraph, layout: NavigationLayout) {
    var selected by rememberSaveable { mutableIntStateOf(0) }
    var reloads by remember { mutableIntStateOf(0) }
    var home by remember { mutableStateOf<LoadState<WorkspaceHome>>(LoadState.Loading) }
    LaunchedEffect(reloads) {
        home = LoadState.Loading
        home = loadHome(graph)
    }
    val tab = ShellTab.entries[selected]
    val body: @Composable (Modifier) -> Unit = { modifier ->
        Column(modifier.fillMaxSize()) {
            TabContent(graph, tab, home, onRetry = { reloads++ })
        }
    }

    when (layout) {
        NavigationLayout.BOTTOM_BAR -> Scaffold(
            bottomBar = {
                NavigationBar {
                    ShellTab.entries.forEachIndexed { index, item ->
                        NavigationBarItem(
                            selected = index == selected,
                            onClick = { selected = index },
                            icon = { Icon(painterResource(item.icon), contentDescription = null) },
                            label = { Text(stringResource(item.label)) },
                        )
                    }
                }
            },
        ) { padding -> body(Modifier.padding(padding)) }
        NavigationLayout.RAIL -> Row(Modifier.fillMaxSize().safeDrawingPadding()) {
            NavigationRail {
                ShellTab.entries.forEachIndexed { index, item ->
                    NavigationRailItem(
                        selected = index == selected,
                        onClick = { selected = index },
                        icon = { Icon(painterResource(item.icon), contentDescription = null) },
                        label = { Text(stringResource(item.label)) },
                    )
                }
            }
            body(Modifier.weight(1f))
        }
    }
}

@Composable
private fun TabContent(graph: AppGraph, tab: ShellTab, home: LoadState<WorkspaceHome>, onRetry: () -> Unit) {
    if (tab == ShellTab.MORE) {
        MoreScreen(graph, (home as? LoadState.Content)?.value)
        return
    }
    LoadStateView(
        state = home,
        emptyTitle = stringResource(R.string.empty_workspaces_title),
        emptyBody = stringResource(R.string.empty_workspaces_body),
        onRetry = onRetry,
    ) { value ->
        val gate = tabGate(tab, value.capabilities)
        if (gate != null) {
            StatusMessage(stringResource(R.string.feature_unavailable_title), stringResource(unavailableReason(gate)))
        } else {
            when (tab) {
                ShellTab.CHATS -> StatusMessage(
                    stringResource(R.string.chats_next_title),
                    stringResource(R.string.chats_next_body, value.workspace.name),
                )
                ShellTab.INBOX -> StatusMessage(stringResource(R.string.coming_title), stringResource(R.string.inbox_next_body))
                ShellTab.TASKS -> StatusMessage(stringResource(R.string.coming_title), stringResource(R.string.tasks_next_body))
                ShellTab.MORE -> Unit
            }
        }
    }
}

@Composable
private fun MoreScreen(graph: AppGraph, home: WorkspaceHome?) {
    val scope = rememberCoroutineScope()
    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(
            text = stringResource(R.string.tab_more),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics { heading() },
        )
        home?.let { Text(stringResource(R.string.more_workspace, it.workspace.name)) }
        OutlinedButton(onClick = { scope.launch { graph.session.signOut() } }) {
            Text(stringResource(R.string.more_sign_out))
        }
    }
}
