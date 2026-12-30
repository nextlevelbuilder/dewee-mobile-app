package com.nextlevelbuilder.dewee.ui.work

import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import com.nextlevelbuilder.dewee.ui.more.AgentManagement
import com.nextlevelbuilder.dewee.ui.more.agentManagement
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.StatusMessage
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** One agent the member may use, from the workspace's live agent list. */
@Composable
fun AgentScreen(session: WorkspaceSession, relay: WorkspaceDataRelay, key: String, onOpen: (AppRoute) -> Unit, onSignIn: () -> Unit, onBack: () -> Unit) {
    var asksToSignIn by rememberSaveable { mutableStateOf(false) }
    if (asksToSignIn) SignInAgainDialog({ asksToSignIn = false }, onSignIn)
    val agents = rememberLiveRead(session, key) { relay.agents(session.workspaceId) }
    val state by agents.state.collectAsStateWithLifecycle()
    val shown = (state as? LoadState.Content)?.value?.agents?.firstOrNull { it.key == key }
    val missingTitle = stringResource(R.string.agent_missing_title)
    val missingBody = stringResource(R.string.agent_missing_body)
    Column(Modifier.fillMaxSize()) {
        DetailHeader(shown?.name?.ifBlank { null } ?: stringResource(R.string.agent_title), onBack)
        LiveReadView(agents, missingTitle, missingBody) { list ->
            val agent = list.agents.firstOrNull { it.key == key }
            if (agent == null) {
                StatusMessage(missingTitle, missingBody)
                return@LiveReadView
            }
            Column(
                modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (agent.isSuper) Text(stringResource(R.string.agent_super), style = MaterialTheme.typography.bodyLarge)
                if (agent.status.isNotBlank()) Text(agentStatusText(agent.status), style = MaterialTheme.typography.bodyLarge)
                val chat = AppRoute.NewChat(agentKey = agent.key)
                if (chat.isValid) Button(onClick = { onOpen(chat) }) { Text(stringResource(R.string.agent_start_chat)) }
                val management = agentManagement(session)
                if (management != AgentManagement.OFF && AgentKeys.isValid(agent.key)) {
                    val manage = { route: AppRoute -> if (management == AgentManagement.ON) onOpen(route) else asksToSignIn = true }
                    OutlinedButton(onClick = { manage(AppRoute.AgentTools(agent.key)) }) {
                        Text(stringResource(R.string.agent_tools_title))
                    }
                    OutlinedButton(onClick = { manage(AppRoute.AgentOversight(agent.key)) }) {
                        Text(stringResource(R.string.agent_oversight_title))
                    }
                }
                TechnicalDetails(R.string.agent_key_label to agent.key)
            }
        }
    }
}

/** The server names the state in its own words. The usual one is translated; any other is shown as it was reported. */
@Composable
internal fun agentStatusText(status: String): String =
    stringResource(R.string.agent_status, if (status == "active") stringResource(R.string.agent_status_active) else status)
