package com.nextlevelbuilder.dewee.ui.rooms

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomDetails
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomHistory
import com.nextlevelbuilder.dewee.core.RoomMember
import com.nextlevelbuilder.dewee.core.RoomRole
import com.nextlevelbuilder.dewee.rooms.RoomWrite
import com.nextlevelbuilder.dewee.rooms.RoomsStore
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.launch

private val VISIBILITIES = listOf("private" to R.string.rooms_visibility_private, "workspace" to R.string.rooms_visibility_workspace)
private const val MAX_NAME = 160
private const val MAX_TOPIC = 4096

private data class Removal(val name: String, val userId: String? = null, val agentKey: String? = null, val isLeaving: Boolean = false)

/** Who is in a room, and what its owner and admins may change. */
@Composable
fun RoomMembersScreen(
    session: WorkspaceSession,
    store: RoomsStore,
    roomId: String,
    hasAgents: Boolean,
    onBack: () -> Unit,
    onLeft: () -> Unit,
) {
    val read = rememberLiveRead(session, roomId) { store.details(roomId) }
    var outcome by remember { mutableStateOf<RoomWrite?>(null) }
    var busy by remember { mutableStateOf(false) }
    var removal by remember { mutableStateOf<Removal?>(null) }
    var historyFor by remember { mutableStateOf<RoomMember?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(store) { store.directory.ensureLoaded() }

    fun change(onDone: () -> Unit = {}, write: suspend () -> RoomWrite) {
        if (busy) return
        busy = true
        outcome = null
        scope.launch {
            val result = write()
            busy = false
            outcome = result
            if (result == RoomWrite.Done) onDone()
        }
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        DetailHeader(stringResource(R.string.rooms_members), onBack)
        WriteProblem(outcome) { outcome = null }
        LiveReadView(store.directory, stringResource(R.string.rooms_no_matches), stringResource(R.string.rooms_no_matches)) { people ->
            LiveReadView(read, stringResource(R.string.rooms_no_matches), stringResource(R.string.rooms_no_matches)) { details ->
                Members(
                    details = details,
                    people = people,
                    store = store,
                    hasAgents = hasAgents,
                    busy = busy,
                    onRemove = { removal = it },
                    onHistory = { historyFor = it },
                    onChange = { done, write -> change(done, write) },
                )
            }
        }
    }

    removal?.let { asked ->
        ConfirmDialog(
            title = stringResource(if (asked.isLeaving) R.string.rooms_leave_title else R.string.rooms_remove_title, asked.name),
            paragraphs = listOf(stringResource(if (asked.isLeaving) R.string.rooms_leave_body else R.string.rooms_remove_body, asked.name)),
            dismissLabel = stringResource(R.string.rooms_keep),
            onDismiss = { removal = null },
            confirmLabel = stringResource(if (asked.isLeaving) R.string.rooms_leave else R.string.rooms_remove_confirm),
            onConfirm = {
                removal = null
                change(onDone = { if (asked.isLeaving) onLeft() }) {
                    asked.agentKey?.let { store.removeAgent(roomId, it) } ?: store.removeMember(roomId, asked.userId.orEmpty())
                }
            },
        )
    }
    historyFor?.let { member ->
        var picked by remember(member) { mutableStateOf(RoomHistory.NONE) }
        AlertDialog(
            onDismissRequest = { historyFor = null },
            title = { Text(stringResource(R.string.rooms_history_title)) },
            text = { Column(Modifier.verticalScroll(rememberScrollState())) { HistoryChoices(picked) { picked = it } } },
            confirmButton = {
                TextButton(onClick = {
                    historyFor = null
                    change { store.setMemberHistory(roomId, member.userId, picked) }
                }) { Text(stringResource(R.string.rooms_apply)) }
            },
            dismissButton = { TextButton(onClick = { historyFor = null }) { Text(stringResource(R.string.rooms_keep)) } },
        )
    }
}

@Composable
private fun HistoryChoices(picked: RoomHistory, enabled: Boolean = true, onPick: (RoomHistory) -> Unit) {
    RoomHistory.entries.filter { it != RoomHistory.UNKNOWN }.forEach {
        PickRow(historyName(it), it == picked, enabled, single = true) { onPick(it) }
    }
}

@Composable
private fun Members(
    details: RoomDetails,
    people: RoomDirectory,
    store: RoomsStore,
    hasAgents: Boolean,
    busy: Boolean,
    onRemove: (Removal) -> Unit,
    onHistory: (RoomMember) -> Unit,
    onChange: (onDone: () -> Unit, write: suspend () -> RoomWrite) -> Unit,
) {
    val room = details.room
    val self = people.selfUserId
    val isOwner = room.role == RoomRole.OWNER
    val manages = room.canManage
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        details.members.forEach { member ->
            val name = if (member.userId == self) stringResource(R.string.rooms_you) else personName(people, member.userId)
            Column {
                Text(name, style = MaterialTheme.typography.bodyLarge)
                Text(roleName(member.role), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (manages && member.userId != self) {
                    FlowRow(Modifier.outdented()) {
                        if (isOwner) {
                            TextButton(onClick = { onHistory(member) }, enabled = !busy) {
                                Text(stringResource(R.string.rooms_history_for, name))
                            }
                        }
                        // An admin does not remove owners or other admins.
                        if (isOwner || (member.role != RoomRole.OWNER && member.role != RoomRole.ADMIN)) {
                            TextButton(onClick = { onRemove(Removal(name, userId = member.userId)) }, enabled = !busy) {
                                Text(stringResource(R.string.rooms_remove, name))
                            }
                        }
                    }
                }
            }
            HorizontalDivider()
        }
        details.agents.forEach { agent ->
            Column {
                Text(agent.name, style = MaterialTheme.typography.bodyLarge)
                Text(stringResource(R.string.rooms_agent), style = MaterialTheme.typography.bodySmall)
                // Removing stays possible while agent replies are off in the workspace.
                if (manages) {
                    TextButton(
                        onClick = { onRemove(Removal(agent.name, agentKey = agent.key)) },
                        enabled = !busy,
                        modifier = Modifier.outdented(),
                    ) { Text(stringResource(R.string.rooms_remove, agent.name)) }
                }
            }
            HorizontalDivider()
        }
        if (manages) {
            GroupDetails(room, store, busy, onChange)
            AddMembers(details, people, store, hasAgents, isOwner, busy, onChange)
            if (isOwner) Defaults(details, store, busy, onChange)
        }
        val owners = details.members.count { it.role == RoomRole.OWNER }
        if (room.isActive && (!isOwner || owners > 1)) {
            val title = roomTitle(room, people)
            OutlinedButton(onClick = { onRemove(Removal(title, userId = self, isLeaving = true)) }, enabled = !busy) {
                Text(stringResource(R.string.rooms_leave))
            }
        }
    }
}

/** Name, topic and visibility of a group, for its owner and admins. */
@Composable
private fun GroupDetails(
    room: Room,
    store: RoomsStore,
    busy: Boolean,
    onChange: (onDone: () -> Unit, write: suspend () -> RoomWrite) -> Unit,
) {
    var open by rememberSaveable { mutableStateOf(false) }
    if (!open) {
        TextButton(onClick = { open = true }, modifier = Modifier.outdented()) { Text(stringResource(R.string.rooms_details)) }
        return
    }
    var name by rememberSaveable { mutableStateOf(room.name) }
    var topic by rememberSaveable { mutableStateOf(room.topic) }
    var visibility by rememberSaveable { mutableStateOf(room.visibility) }
    // The room as the fields were last filled from it. When it changes elsewhere, what the person has
    // not edited follows, so it is not overwritten; what they typed stays.
    var baseName by rememberSaveable { mutableStateOf(room.name) }
    var baseTopic by rememberSaveable { mutableStateOf(room.topic) }
    var baseVisibility by rememberSaveable { mutableStateOf(room.visibility) }
    LaunchedEffect(room.version) {
        if (name == baseName) name = room.name
        if (topic == baseTopic) topic = room.topic
        if (visibility == baseVisibility) visibility = room.visibility
        baseName = room.name
        baseTopic = room.topic
        baseVisibility = room.visibility
    }
    OutlinedTextField(
        value = name,
        onValueChange = { name = it.take(MAX_NAME) },
        enabled = !busy,
        label = { Text(stringResource(R.string.rooms_name)) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
        value = topic,
        onValueChange = { topic = it.take(MAX_TOPIC) },
        enabled = !busy,
        label = { Text(stringResource(R.string.rooms_topic)) },
        minLines = 2,
        maxLines = 8,
        modifier = Modifier.fillMaxWidth(),
    )
    SectionTitle(stringResource(R.string.rooms_visibility))
    Column(Modifier.fillMaxWidth()) {
        VISIBILITIES.forEach { (value, label) ->
            PickRow(stringResource(label), value == visibility, !busy, single = true) { visibility = value }
        }
    }
    Text(stringResource(R.string.rooms_visibility_hint), style = MaterialTheme.typography.bodySmall)
    val newName = name.trim()
    val newTopic = topic.trim()
    val changed = newName != room.name || newTopic != room.topic || visibility != room.visibility
    Button(
        enabled = !busy && newName.isNotEmpty() && changed,
        onClick = {
            onChange({ open = false }) {
                store.update(
                    room.id,
                    room.version,
                    name = newName.takeIf { it != room.name },
                    topic = newTopic.takeIf { it != room.topic },
                    visibility = visibility.takeIf { it != room.visibility },
                )
            }
        },
    ) { Text(stringResource(R.string.rooms_details_save)) }
}

@Composable
private fun AddMembers(
    details: RoomDetails,
    people: RoomDirectory,
    store: RoomsStore,
    hasAgents: Boolean,
    isOwner: Boolean,
    busy: Boolean,
    onChange: (onDone: () -> Unit, write: suspend () -> RoomWrite) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    var users by remember { mutableStateOf(emptySet<String>()) }
    var agents by remember { mutableStateOf(emptySet<String>()) }
    var role by remember { mutableStateOf(RoomRole.MEMBER) }
    if (!open) {
        Button(onClick = { open = true }) { Text(stringResource(R.string.rooms_add)) }
        return
    }
    LaunchedEffect(store, hasAgents) { if (hasAgents) store.agents.ensureLoaded() }
    val present = details.members.map { it.userId }.toSet()
    PeoplePicker(people, people.users.map { it.userId }.toSet() - present - people.selfUserId, users, !busy) {
        users = if (it in users) users - it else users + it
    }
    if (hasAgents) {
        AgentPicker(store, agents, !busy, exclude = details.agents.map { it.key }.toSet()) {
            agents = if (it in agents) agents - it else agents + it
        }
    } else {
        Text(stringResource(R.string.rooms_agents_unavailable), style = MaterialTheme.typography.bodyMedium)
    }
    if (users.isNotEmpty()) {
        SectionTitle(stringResource(R.string.rooms_role_new))
        RoomRole.entries
            .filter { it != RoomRole.UNKNOWN && (isOwner || (it != RoomRole.OWNER && it != RoomRole.ADMIN)) }
            .forEach { PickRow(roleName(it), it == role, !busy, single = true) { role = it } }
    }
    Button(
        enabled = !busy && (users.isNotEmpty() || (hasAgents && agents.isNotEmpty())),
        onClick = {
            val chosen = users.toList()
            val chosenAgents = if (hasAgents) agents.toList() else emptyList()
            onChange({
                users = emptySet()
                agents = emptySet()
                open = false
            }) { store.invite(details.room.id, chosen, chosenAgents, role) }
        },
    ) { Text(stringResource(if (busy) R.string.rooms_saving else R.string.rooms_add_selected)) }
}

@Composable
private fun Defaults(
    details: RoomDetails,
    store: RoomsStore,
    busy: Boolean,
    onChange: (onDone: () -> Unit, write: suspend () -> RoomWrite) -> Unit,
) {
    val room = details.room
    var open by remember { mutableStateOf(false) }
    if (!open) {
        TextButton(onClick = { open = true }, modifier = Modifier.outdented()) { Text(stringResource(R.string.rooms_defaults)) }
        return
    }
    // Keyed by the version, so a change made elsewhere is shown before it can be overwritten.
    var newMembers by remember(room.version) { mutableStateOf(room.newMemberHistory) }
    var returning by remember(room.version) { mutableStateOf(room.returningMemberHistory) }
    SectionTitle(stringResource(R.string.rooms_history_new))
    Column(Modifier.fillMaxWidth()) { HistoryChoices(newMembers, !busy) { newMembers = it } }
    SectionTitle(stringResource(R.string.rooms_history_returning))
    Column(Modifier.fillMaxWidth()) { HistoryChoices(returning, !busy) { returning = it } }
    Button(
        enabled = !busy && (newMembers != room.newMemberHistory || returning != room.returningMemberHistory) &&
            newMembers != RoomHistory.UNKNOWN && returning != RoomHistory.UNKNOWN,
        onClick = { onChange({}) { store.setDefaults(room, newMembers, returning) } },
    ) { Text(stringResource(R.string.rooms_apply)) }
}
