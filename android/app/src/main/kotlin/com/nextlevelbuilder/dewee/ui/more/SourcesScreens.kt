package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.GoogleStatus
import com.nextlevelbuilder.dewee.core.SheetPreset
import com.nextlevelbuilder.dewee.core.SourceBinding
import com.nextlevelbuilder.dewee.core.SourceEvent
import com.nextlevelbuilder.dewee.core.SourceEvents
import com.nextlevelbuilder.dewee.core.SourceRows
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.integrations.SourcesStore
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.IntegrationRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant
import java.time.temporal.ChronoUnit

private val SHEET_NAME = Regex("^[a-z0-9_-]{1,64}$")

@Composable
fun SourcesScreen(session: WorkspaceSession, store: SourcesStore, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val access by session.access.collectAsStateWithLifecycle()
    val hasGoogle = access.capabilities.isUsable(CapabilityGroup.SOURCES, "google")
    val bindings by store.bindings.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.bindings.ensureLoaded() }
    MoreDetail(stringResource(R.string.sources_title), onBack) {
        ScrollingText {
            if (hasGoogle) Google(store)
            Subheading(stringResource(R.string.sources_connected))
            // Inside a scrolling screen, so this state may not fill one of its own.
            when (val state = bindings) {
                com.nextlevelbuilder.dewee.workspace.LoadState.Loading -> Busy(stringResource(R.string.state_loading))
                is com.nextlevelbuilder.dewee.workspace.LoadState.Content -> Bindings(state.value.bindings, state.value.truncated, onOpen)
                else -> {
                    Status(stringResource(R.string.sources_unread))
                    OutlinedButton(onClick = store.bindings::refresh) { Text(stringResource(R.string.action_retry)) }
                }
            }
        }
    }
}

@Composable
private fun Bindings(bindings: List<SourceBinding>, truncated: Boolean, onOpen: (AppRoute) -> Unit) {
    if (bindings.isEmpty()) Supporting(stringResource(R.string.sources_empty))
    bindings.forEach { binding ->
        val kind = when (binding.kind) {
            "calendar" -> stringResource(R.string.sources_calendar)
            "table" -> stringResource(R.string.sources_table)
            else -> null
        }
        val owner = when {
            binding.scope == "workspace" -> stringResource(R.string.sources_shared)
            binding.owned -> stringResource(R.string.sources_yours)
            else -> binding.ownerName
        }
        val body = listOfNotNull(kind, binding.name, owner).joinToString(" · ")
        val open = { onOpen(MoreRoute.Source(binding.id)) }.takeIf { kind != null }
        MoreRow(binding.title.ifBlank { binding.name }, body, inset = androidx.compose.ui.unit.Dp(0f), onClick = open)
    }
    if (truncated) Supporting(stringResource(R.string.sources_truncated))
}

@Composable
private fun Google(store: SourcesStore) {
    val status by store.google.state.collectAsStateWithLifecycle()
    val step by store.step.collectAsStateWithLifecycle()
    var asksDisconnect by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(store) { store.google.ensureLoaded() }
    Subheading(stringResource(R.string.google_title))
    val google: GoogleStatus = when (val state = status) {
        is com.nextlevelbuilder.dewee.workspace.LoadState.Content -> state.value
        com.nextlevelbuilder.dewee.workspace.LoadState.Loading -> return Busy(stringResource(R.string.state_loading))
        else -> {
            Status(stringResource(R.string.google_unread))
            OutlinedButton(onClick = store.google::refresh) { Text(stringResource(R.string.action_retry)) }
            return
        }
    }
    val own = google.own
    Text(
        when (own?.status) {
            null -> stringResource(R.string.google_none)
            "connected" -> stringResource(R.string.google_connected, own.googleEmail.orEmpty())
            "pending_authorization" -> stringResource(R.string.google_pending)
            "pending_confirmation" -> stringResource(R.string.google_confirm, own.googleEmail.orEmpty())
            "reconnect_required" -> stringResource(R.string.google_reconnect)
            else -> stringResource(R.string.more_connector_unknown)
        },
    )
    BrowserStepView(step, stringResource(R.string.google_finish), onOpened = store::opened)
    val idle = !step.isBusy
    if (own?.status == "pending_confirmation") {
        Button(onClick = { store.confirm() }, enabled = idle) { Text(stringResource(R.string.google_confirm_button)) }
    }
    if (own == null || own.status == "reconnect_required") {
        if (google.handoffAvailable) {
            Button(onClick = { store.connect() }, enabled = idle) { Text(stringResource(R.string.google_connect)) }
        } else {
            Supporting(stringResource(R.string.google_no_handoff))
        }
    }
    when (own?.status) {
        "pending_authorization", "pending_confirmation" ->
            TextButton(onClick = { store.cancel() }, enabled = idle) { Text(stringResource(R.string.google_cancel)) }
        "connected", "reconnect_required" ->
            TextButton(onClick = { asksDisconnect = true }, enabled = idle) { Text(stringResource(R.string.google_disconnect)) }
    }
    OutlinedButton(onClick = store.google::refresh) { Text(stringResource(R.string.google_check)) }
    if (own?.status == "connected" && "sheets" in own.products && google.pickerAvailable) SheetPicker(store)
    if (asksDisconnect) {
        ConfirmDialog(
            title = stringResource(R.string.google_disconnect_title),
            paragraphs = listOf(stringResource(R.string.google_disconnect_body)),
            dismissLabel = stringResource(R.string.action_cancel_change),
            onDismiss = { asksDisconnect = false },
            confirmLabel = stringResource(R.string.google_disconnect),
            onConfirm = {
                asksDisconnect = false
                store.disconnect()
            },
        )
    }
}

@Composable
private fun SheetPicker(store: SourcesStore) {
    val pick by store.pick.collectAsStateWithLifecycle()
    var name by rememberSaveable { mutableStateOf("") }
    var preset by rememberSaveable { mutableStateOf(SheetPreset.STOCK) }
    Subheading(stringResource(R.string.sheet_title))
    val current = pick
    if (current?.status != null) {
        Status(
            stringResource(
                when (current.status) {
                    "pending" -> R.string.sheet_pending
                    "completed" -> R.string.sheet_completed
                    "expired" -> R.string.sheet_expired
                    else -> R.string.sheet_failed
                },
            ),
        )
    }
    if (current != null) {
        val finished = current.status != "pending"
        val step = if (finished) current.step.copy(page = null) else current.step
        BrowserStepView(step, stringResource(R.string.sheet_finish), onOpened = store::pickOpened)
    }
    if (current?.status == "pending") {
        OutlinedButton(onClick = store::checkPick, enabled = !current.step.isBusy) { Text(stringResource(R.string.google_check)) }
        TextButton(onClick = store::dismissPick) { Text(stringResource(R.string.sheet_stop)) }
        return
    }
    Choices(
        listOf(SheetPreset.STOCK to stringResource(R.string.sheet_stock), SheetPreset.ORDERS to stringResource(R.string.sheet_orders)),
        preset,
    ) { preset = it }
    Field(
        value = name,
        onChange = { name = it.lowercase().take(64) },
        label = stringResource(R.string.sheet_name),
        error = stringResource(R.string.sheet_name_invalid).takeIf { name.isNotEmpty() && !SHEET_NAME.matches(name) },
    )
    Button(
        onClick = { store.startPick(name, preset) },
        enabled = SHEET_NAME.matches(name) && current?.step?.isBusy != true,
    ) { Text(stringResource(R.string.sheet_choose)) }
}

private sealed interface SourceContent {
    val title: String

    data class Events(override val title: String, val events: SourceEvents) : SourceContent

    data class Rows(override val title: String, val rows: SourceRows) : SourceContent

    data object Missing : SourceContent {
        override val title = ""
    }
}

/** What one source holds: the next 30 days of a calendar, or the first rows of a table. */
@Composable
fun SourceScreen(session: WorkspaceSession, relay: IntegrationRelay, id: String, onBack: () -> Unit) {
    val source = rememberLiveRead(session, id) { read(session.workspaceId, relay, id) }
    val state by source.state.collectAsStateWithLifecycle()
    LaunchedEffect(source) { source.ensureLoaded() }
    val title = (state as? com.nextlevelbuilder.dewee.workspace.LoadState.Content)?.value?.title
    MoreDetail(title?.ifBlank { null } ?: stringResource(R.string.sources_one), onBack) {
        LoadStateView(state, stringResource(R.string.sources_one), stringResource(R.string.write_gone), onRetry = source::refresh) { content ->
            ScrollingText {
                when (content) {
                    SourceContent.Missing -> Text(stringResource(R.string.write_gone))
                    is SourceContent.Events -> {
                        Supporting(stringResource(R.string.sources_next_days))
                        if (content.events.events.isEmpty()) Text(stringResource(R.string.sources_no_events))
                        content.events.events.forEach { EventRow(it) }
                        if (content.events.truncated) Supporting(stringResource(R.string.sources_more_not_shown))
                        SnapshotNote(content.events.snapshotAt)
                    }
                    is SourceContent.Rows -> {
                        val rows = content.rows
                        if (rows.rows.isEmpty()) Text(stringResource(R.string.sources_no_rows))
                        rows.rows.forEach { row ->
                            val line = rows.cells(row).joinToString("\n") { "${it.first}: ${it.second}" }
                            if (line.isNotEmpty()) Text(line, modifier = androidx.compose.ui.Modifier)
                            androidx.compose.material3.HorizontalDivider()
                        }
                        if (rows.totalRows > rows.rows.size) Supporting(stringResource(R.string.sources_more_not_shown))
                        SnapshotNote(rows.snapshotAt)
                    }
                }
            }
        }
    }
}

private suspend fun read(workspaceId: String, relay: IntegrationRelay, id: String): SourceContent {
    val binding = relay.sourceBindings(workspaceId).bindings.firstOrNull { it.id == id } ?: return SourceContent.Missing
    val title = binding.title.ifBlank { binding.name }
    return when (binding.kind) {
        "calendar" -> {
            val from = Instant.now().truncatedTo(ChronoUnit.SECONDS)
            val to = from.plus(30, ChronoUnit.DAYS)
            SourceContent.Events(title, relay.sourceEvents(workspaceId, id, from.toString(), to.toString()))
        }
        "table" -> SourceContent.Rows(title, relay.sourceRows(workspaceId, id))
        else -> throw RelayError.Malformed(null, null)
    }
}

@Composable
private fun EventRow(event: SourceEvent) {
    val locale = appLocale()
    fun moment(value: String) = wireInstantOrNull(value)?.let { formatMoment(it, locale) } ?: value
    val time = if (event.allDay) {
        stringResource(R.string.sources_all_day, event.start.take(10))
    } else {
        stringResource(R.string.sources_from_to, moment(event.start), moment(event.end))
    }
    MoreRow(event.title, listOfNotNull(time, event.location).joinToString("\n"), inset = androidx.compose.ui.unit.Dp(0f))
}

@Composable
private fun SnapshotNote(at: String) {
    wireInstantOrNull(at)?.let { Supporting(stringResource(R.string.sources_as_of, formatMoment(it, appLocale()))) }
}
