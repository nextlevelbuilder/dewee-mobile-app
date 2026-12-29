package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.integrations.ReconnectStore
import com.nextlevelbuilder.dewee.network.IntegrationRelay
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** One connector. Signing it in again happens on the web console, in the system browser. */
@Composable
fun ConnectorScreen(
    session: WorkspaceSession,
    relay: IntegrationRelay,
    store: ReconnectStore,
    serverHost: String,
    id: String,
    onBack: () -> Unit,
) {
    val connector = rememberLiveRead(session, id) { relay.connector(session.workspaceId, id) }
    val state by connector.state.collectAsStateWithLifecycle()
    val steps by store.steps.collectAsStateWithLifecycle()
    val access by session.access.collectAsStateWithLifecycle()
    LaunchedEffect(connector) { connector.ensureLoaded() }
    MoreDetail(stringResource(R.string.connector_title), onBack) {
        LoadStateView(state, stringResource(R.string.connector_title), stringResource(R.string.write_gone), onRetry = connector::refresh) { shown ->
            ScrollingText {
                Subheading(shown.name)
                Text(stringResource(R.string.more_connector_line, connectorKind(shown), stringResource(connectorStatus(shown))))
                shown.lastErrorCode?.let { Supporting(stringResource(R.string.more_connector_error, it)) }
                if (shown.needsReconnect && !access.role.canManageWorkspace) Text(stringResource(R.string.more_connector_reconnect))
                if (access.role.canManageWorkspace) {
                    steps[id]?.let { BrowserStepView(it, stringResource(R.string.connector_finish), onOpened = { store.opened(id) }) }
                    if (shown.needsReconnect) {
                        Button(onClick = { store.reconnect(shown, serverHost) }, enabled = steps[id]?.isBusy != true) {
                            Text(stringResource(R.string.connector_reconnect))
                        }
                    }
                }
                OutlinedButton(onClick = connector::refresh) { Text(stringResource(R.string.action_check_again)) }
            }
        }
    }
}

/** The skills installed in the workspace. Installing one happens on the web console. */
@Composable
fun SkillsScreen(session: WorkspaceSession, relay: IntegrationRelay, onBack: () -> Unit) {
    val skills = rememberLiveRead(session, Unit) { relay.installedSkills(session.workspaceId) }
    val state by skills.state.collectAsStateWithLifecycle()
    LaunchedEffect(skills) { skills.ensureLoaded() }
    MoreDetail(stringResource(R.string.skills_title), onBack) {
        LoadStateView(state, stringResource(R.string.skills_title), stringResource(R.string.skills_empty), onRetry = skills::refresh) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(list.items.rows) { skill ->
                    MoreRow(skill.name, listOf(skill.version, skill.source, skill.status).filter { it.isNotBlank() }.joinToString(" · "))
                }
                item {
                    if (list.items.rows.isEmpty() && !list.incomplete) Note(stringResource(R.string.skills_empty))
                    if (list.incomplete || list.items.unreadable > 0) Note(stringResource(R.string.skills_incomplete))
                    if (list.truncated) Note(stringResource(R.string.skills_truncated))
                }
            }
        }
    }
}
