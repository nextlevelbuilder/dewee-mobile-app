package com.nextlevelbuilder.dewee.ui.rooms

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.rooms.RoomWrite
import com.nextlevelbuilder.dewee.rooms.RoomsStore
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.workspace.LoadState

private val StringSet = listSaver<Set<String>, String>(save = { it.toList() }, restore = { it.toSet() })

/** A new private group, or a direct message with one person. */
@Composable
fun NewRoomScreen(
    store: RoomsStore,
    isDirect: Boolean,
    hasAgents: Boolean,
    onCreated: (String) -> Unit,
    onBack: () -> Unit,
) {
    var name by rememberSaveable { mutableStateOf("") }
    var people by rememberSaveable(stateSaver = StringSet) { mutableStateOf(emptySet<String>()) }
    var agents by rememberSaveable(stateSaver = StringSet) { mutableStateOf(emptySet<String>()) }
    val creations by store.creations.collectAsStateWithLifecycle()
    val creation = creations[isDirect]
    val busy = creation?.isSending == true
    val outcome = creation?.made?.takeIf { it.roomId == null }?.result
    val leave = {
        store.leaveCreate(isDirect)
        onBack()
    }
    BackHandler(onBack = leave)
    LaunchedEffect(store, isDirect) { store.enterCreate(isDirect) }
    LaunchedEffect(creation?.made?.roomId) {
        val id = creation?.made?.roomId ?: return@LaunchedEffect
        store.clearCreate(isDirect)
        onCreated(id)
    }
    LaunchedEffect(store, hasAgents) {
        store.directory.ensureLoaded()
        if (hasAgents) store.agents.ensureLoaded()
    }
    // A create that may have happened is not sent again from here.
    val isLocked = busy || outcome is RoomWrite.Unknown

    Column(Modifier.fillMaxSize().imePadding()) {
        DetailHeader(stringResource(if (isDirect) R.string.rooms_new_direct else R.string.rooms_new_group), leave)
        WriteProblem(outcome) { if (outcome !is RoomWrite.Unknown) store.clearCreate(isDirect) }
        LiveReadView(store.directory, stringResource(R.string.rooms_no_matches), stringResource(R.string.rooms_no_matches)) { directory ->
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (!isDirect) {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it.take(MAX_NAME) },
                        enabled = !isLocked,
                        label = { Text(stringResource(R.string.rooms_name)) },
                        supportingText = { Text(stringResource(R.string.rooms_name_hint)) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                PeoplePicker(directory, directory.users.map { it.userId }.toSet() - directory.selfUserId, people, !isLocked, isDirect) {
                    people = if (isDirect) setOf(it) else if (it in people) people - it else people + it
                }
                if (!isDirect) {
                    if (hasAgents) {
                        AgentPicker(store, agents, !isLocked, exclude = emptySet()) {
                            agents = if (it in agents) agents - it else agents + it
                        }
                    } else {
                        Text(stringResource(R.string.rooms_agents_unavailable), style = MaterialTheme.typography.bodyMedium)
                    }
                }
                val ready = if (isDirect) people.size == 1 else name.isNotBlank()
                Button(
                    enabled = ready && !isLocked,
                    onClick = {
                        store.startCreate(isDirect, name, people.toList(), if (hasAgents) agents.toList() else emptyList())
                    },
                ) {
                    Text(
                        stringResource(
                            when {
                                busy -> R.string.rooms_saving
                                isDirect -> R.string.rooms_start_direct
                                else -> R.string.rooms_create
                            },
                        ),
                    )
                }
            }
        }
    }
}

/** People by name, narrowed by what is typed. [eligible] is who can be picked here. */
@Composable
internal fun PeoplePicker(
    directory: RoomDirectory,
    eligible: Set<String>,
    picked: Set<String>,
    enabled: Boolean,
    single: Boolean = false,
    onPick: (String) -> Unit,
) {
    var query by rememberSaveable { mutableStateOf("") }
    SectionTitle(stringResource(R.string.rooms_people))
    OutlinedTextField(
        value = query,
        onValueChange = { query = it },
        label = { Text(stringResource(R.string.rooms_search)) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    val listed = directory.users.filter { it.userId in eligible && it.name.contains(query.trim(), ignoreCase = true) }
    if (listed.isEmpty()) Text(stringResource(R.string.rooms_no_matches))
    listed.forEach { person ->
        PickRow(person.name, person.userId in picked, enabled, single) { onPick(person.userId) }
    }
    if (directory.truncated) Text(stringResource(R.string.rooms_directory_truncated), style = MaterialTheme.typography.bodySmall)
}

@Composable
internal fun AgentPicker(store: RoomsStore, picked: Set<String>, enabled: Boolean, exclude: Set<String>, onPick: (String) -> Unit) {
    val state by store.agents.state.collectAsStateWithLifecycle()
    SectionTitle(stringResource(R.string.rooms_agents))
    when (val agents = state) {
        is LoadState.Content -> agents.value.filter { it.key !in exclude }.forEach { agent ->
            PickRow(agent.name.ifBlank { agent.key }, agent.key in picked, enabled) { onPick(agent.key) }
        }
        LoadState.Loading -> Text(stringResource(R.string.state_loading))
        LoadState.Empty -> Text(stringResource(R.string.rooms_no_matches))
        else -> TextButton(onClick = store.agents::refresh) { Text(stringResource(R.string.action_retry)) }
    }
}

private const val MAX_NAME = 160
