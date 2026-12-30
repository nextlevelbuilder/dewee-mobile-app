package com.nextlevelbuilder.dewee.ui.more

import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.Connector
import com.nextlevelbuilder.dewee.core.ConnectorList
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.work.agentStatusText
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** Every agent this member may chat with. */
@Composable
fun AgentsScreen(session: WorkspaceSession, agents: LiveRead<AgentList>, onOpen: (AppRoute) -> Unit, onSignIn: () -> Unit, onBack: () -> Unit) {
    var asksToSignIn by rememberSaveable { mutableStateOf(false) }
    if (asksToSignIn) SignInAgainDialog({ asksToSignIn = false }, onSignIn)
    MoreDetail(stringResource(R.string.more_agents), onBack) {
        val management = agentManagement(session)
        if (management != AgentManagement.OFF) {
            OutlinedButton(onClick = { if (management == AgentManagement.ON) onOpen(AppRoute.NewAgent) else asksToSignIn = true }, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Text(stringResource(R.string.agent_new_title))
            }
        }
        LiveReadView(agents, stringResource(R.string.more_agents_empty_title), stringResource(R.string.more_agents_empty_body)) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(list.agents.distinctBy { it.key }, key = { it.key }) { agent ->
                    val body = when {
                        agent.isSuper -> stringResource(R.string.agent_super)
                        agent.status.isNotBlank() -> agentStatusText(agent.status)
                        else -> null
                    }
                    MoreRow(agent.name.ifBlank { agent.key }, body) { onOpen(AppRoute.Agent(agent.key)) }
                }
            }
        }
    }
}

/** The services an admin connected for the agents. */
@Composable
fun ConnectorsScreen(session: WorkspaceSession, connectors: LiveRead<ConnectorList>, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    MoreDetail(stringResource(R.string.more_connectors), onBack) {
        if (access.role.canManageWorkspace) MoreRow(stringResource(R.string.skills_title), stringResource(R.string.skills_body)) { onOpen(MoreRoute.Skills) }
        LiveReadView(connectors, stringResource(R.string.more_connectors_empty_title), stringResource(R.string.more_connectors_empty_body)) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(list.connectors.rows.distinctBy { it.id }, key = { it.id }) { connector ->
                    ConnectorRow(connector) { onOpen(MoreRoute.Connector(connector.id)) }
                }
                item(key = "notes") {
                    val unreadable = list.connectors.unreadable
                    if (unreadable > 0) Note(pluralStringResource(R.plurals.more_connectors_unreadable, unreadable, unreadable))
                    if (list.truncated) Note(stringResource(R.string.more_connectors_truncated))
                    Note(stringResource(R.string.more_connectors_note))
                }
            }
        }
    }
}

@Composable
internal fun Note(text: String) = Supporting(text, Modifier.padding(horizontal = 16.dp, vertical = 8.dp))

@Composable
private fun ConnectorRow(connector: Connector, onClick: () -> Unit) {
    val lines = listOfNotNull(
        stringResource(R.string.more_connector_line, connectorKind(connector), stringResource(connectorStatus(connector))),
        stringResource(R.string.more_connector_reconnect).takeIf { connector.needsReconnect },
        connector.lastErrorCode?.let { stringResource(R.string.more_connector_error, it) },
    )
    MoreRow(connector.name, lines.joinToString("\n"), onClick = onClick)
}

@Composable
internal fun connectorKind(connector: Connector): String = when (connector.kind) {
    "mcp" -> stringResource(R.string.more_connector_mcp, connector.transport)
    "channel" -> stringResource(R.string.more_connector_channel, connector.transport)
    else -> connector.transport
}

/** A status this build does not know is said to be unknown; it is never shown as connected. */
@StringRes
internal fun connectorStatus(connector: Connector): Int = when {
    !connector.enabled -> R.string.more_connector_disabled
    else -> when (connector.status) {
        "connected" -> R.string.more_connector_connected
        "enabled" -> R.string.more_connector_enabled
        "pending" -> R.string.more_connector_pending
        "authorization_required" -> R.string.more_connector_sign_in
        "reauthorization_required" -> R.string.more_connector_sign_in_again
        "awaiting_consent" -> R.string.more_connector_consent
        "inbound_unverifiable" -> R.string.more_connector_unverifiable
        "disabled" -> R.string.more_connector_disabled
        else -> R.string.more_connector_unknown
    }
}
