package com.nextlevelbuilder.dewee.ui.devbox

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.DevBox
import com.nextlevelbuilder.dewee.core.DevBoxState
import com.nextlevelbuilder.dewee.core.DevBoxTask
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.devbox.ControlNote
import com.nextlevelbuilder.dewee.devbox.ControlState
import com.nextlevelbuilder.dewee.devbox.DevBoxDetail
import com.nextlevelbuilder.dewee.devbox.DevBoxStore
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.DevBoxAction
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.CopyButton
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.copyText
import com.nextlevelbuilder.dewee.ui.isOpenRow
import com.nextlevelbuilder.dewee.ui.more.MoreDetail
import com.nextlevelbuilder.dewee.ui.more.MoreRow
import com.nextlevelbuilder.dewee.ui.more.Note
import com.nextlevelbuilder.dewee.ui.more.Subheading
import com.nextlevelbuilder.dewee.ui.more.Supporting
import com.nextlevelbuilder.dewee.ui.outdented
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow
import com.nextlevelbuilder.dewee.workspace.LoadState

/** Whether this sign-in and server let the person wake, sleep and stop DevBoxes. */
enum class DevBoxControls { OFF, SIGN_IN, ON }

fun devBoxControls(supported: Boolean, state: FeatureState): DevBoxControls = when {
    !supported -> DevBoxControls.OFF
    state == FeatureState.ON -> DevBoxControls.ON
    state == FeatureState.SCOPE_REQUIRED -> DevBoxControls.SIGN_IN
    else -> DevBoxControls.OFF
}

@Composable
fun DevBoxListScreen(store: DevBoxStore, onOpen: (MoreRoute) -> Unit, onBack: () -> Unit) {
    MoreDetail(stringResource(R.string.devbox_title), onBack) {
        LiveReadView(store.boxes, stringResource(R.string.devbox_empty_title), stringResource(R.string.devbox_empty_body)) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(list.devboxes.distinctBy { it.id }, key = { it.id }) { box ->
                    val route = MoreRoute.DevBox(box.id)
                    MoreRow(
                        boxName(box),
                        stringResource(R.string.devbox_line, stringResource(stateText(box.lifecycle)), sizeText(box.preset)),
                        isOpen = isOpenRow(route),
                    ) { onOpen(route) }
                }
                if (list.truncated) item(key = "truncated") { Note(stringResource(R.string.devbox_truncated)) }
            }
        }
    }
}

@Composable
fun DevBoxScreen(detail: DevBoxDetail, controls: DevBoxControls, onSignIn: () -> Unit, onBack: () -> Unit) {
    val control by detail.control.collectAsStateWithLifecycle()
    val tasks by detail.tasks.state.collectAsStateWithLifecycle()
    LifecycleStartEffect(detail) {
        detail.onShown()
        onStopOrDispose { detail.onHidden() }
    }
    val state by detail.box.state.collectAsStateWithLifecycle()
    val title = (state as? LoadState.Content)?.value?.let { boxName(it) }
        ?: stringResource(R.string.devbox_title)
    MoreDetail(title, onBack) {
        LiveReadView(detail.box, stringResource(R.string.devbox_title), stringResource(R.string.devbox_note_gone)) { box ->
            LazyColumn(Modifier.fillMaxSize()) {
                item(key = "box") {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Column(Modifier.semantics(mergeDescendants = true) {}) {
                            Text(stringResource(stateText(box.lifecycle)), style = MaterialTheme.typography.headlineSmall)
                            Supporting(sizeText(box.preset))
                        }
                        Controls(box, detail, control, controls, onSignIn)
                    }
                    HorizontalDivider()
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) { Subheading(stringResource(R.string.devbox_tasks)) }
                }
                when (val read = tasks) {
                    is LoadState.Content -> {
                        items(read.value.tasks.distinctBy { it.id }, key = { "task-${it.id}" }) { TaskRow(it) }
                        if (read.problem != null) item(key = "stale") { TasksProblem(detail) }
                    }
                    LoadState.Empty ->
                        item(key = "none") { Note(stringResource(R.string.devbox_tasks_empty)) }
                    LoadState.Loading ->
                        item(key = "loading") { Note(stringResource(R.string.state_loading)) }
                    else -> item(key = "failed") { TasksProblem(detail) }
                }
            }
        }
    }
    control.confirm?.let { asked ->
        val box = (state as? LoadState.Content)?.value
        val name = box?.let { boxName(it) } ?: stringResource(R.string.devbox_unnamed)
        val sleeping = asked.action == DevBoxAction.SLEEP
        ConfirmDialog(
            title = stringResource(if (sleeping) R.string.devbox_confirm_sleep_title else R.string.devbox_confirm_stop_title, name),
            paragraphs = listOf(stringResource(if (sleeping) R.string.devbox_confirm_sleep_body else R.string.devbox_confirm_stop_body)),
            dismissLabel = stringResource(R.string.devbox_keep_running),
            onDismiss = detail::keep,
            confirmLabel = stringResource(if (sleeping) R.string.devbox_confirm_sleep else R.string.devbox_confirm_stop),
            onConfirm = detail::confirm,
        )
    }
}

@Composable
private fun TasksProblem(detail: DevBoxDetail) {
    Column(Modifier.padding(horizontal = 16.dp)) {
        Supporting(stringResource(R.string.devbox_tasks_failed))
        OutlinedButton(onClick = detail.tasks::refresh) { Text(stringResource(R.string.action_retry)) }
    }
}

/** A box that is starting, failed or in a state this build does not know gets no button. */
@Composable
private fun Controls(box: DevBox, detail: DevBoxDetail, control: ControlState, controls: DevBoxControls, onSignIn: () -> Unit) {
    if (controls == DevBoxControls.SIGN_IN) {
        Supporting(stringResource(R.string.devbox_sign_in))
        SignInAgain(onSignIn)
    }
    if (controls != DevBoxControls.ON) return
    val offers = when (box.lifecycle) {
        DevBoxState.SLEEPING -> listOf(DevBoxAction.WAKE to R.string.devbox_wake)
        DevBoxState.STOPPED -> listOf(DevBoxAction.WAKE to R.string.devbox_start)
        DevBoxState.READY -> listOf(DevBoxAction.SLEEP to R.string.devbox_sleep, DevBoxAction.STOP to R.string.devbox_stop)
        else -> emptyList()
    }
    val allowed = box.canControl && box.revision != null
    if (allowed && offers.isNotEmpty()) {
        val enabled = control.sending == null && control.confirm == null && !control.mustRead
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            offers.forEach { (action, label) ->
                if (action == DevBoxAction.STOP) {
                    OutlinedButton(onClick = { detail.press(action) }, enabled = enabled) { Text(stringResource(label)) }
                } else {
                    Button(onClick = { detail.press(action) }, enabled = enabled) { Text(stringResource(label)) }
                }
            }
        }
        Supporting(
            stringResource(
                when (box.lifecycle) {
                    DevBoxState.SLEEPING -> R.string.devbox_about_wake
                    DevBoxState.STOPPED -> R.string.devbox_about_start
                    else -> R.string.devbox_about_ready
                },
            ),
        )
    }
    control.sending?.let { Status(stringResource(sendingText(it, box.lifecycle))) }
    // A note about a state the box has left says nothing any more.
    control.note?.takeIf { control.mustRead || it.state == null || it.state == box.state }?.let { note ->
        val words = listOfNotNull(
            stringResource(noteText(note.kind)),
            stringResource(R.string.devbox_checks_waiting).takeIf { note.checksWaiting },
            stringResource(R.string.devbox_reading).takeIf { control.mustRead },
        )
        Status(words.joinToString(" "))
        if (control.mustRead) {
            OutlinedButton(onClick = detail::readAgain) { Text(stringResource(R.string.devbox_read_again)) }
        }
        note.requestId?.let { id ->
            val context = LocalContext.current
            val label = stringResource(R.string.chat_copy_request_id)
            CopyButton(label, Modifier.outdented()) { copyText(context, label, id) }
        }
    }
}

@Composable
private fun SignInAgain(onSignIn: () -> Unit) {
    var asks by rememberSaveable { mutableStateOf(false) }
    OutlinedButton(onClick = { asks = true }) { Text(stringResource(R.string.signin_button)) }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.more_sign_in_again_title),
            paragraphs = listOf(stringResource(R.string.more_sign_in_again_body), stringResource(R.string.more_sign_in_again_drafts)),
            dismissLabel = stringResource(R.string.more_not_now),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.signin_button),
            isDestructive = false,
            onConfirm = {
                asks = false
                onSignIn()
            },
        )
    }
}

@Composable
private fun Status(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
private fun TaskRow(task: DevBoxTask) {
    val now by rememberNow()
    val runtime = when (task.runtime) {
        "claude" -> "Claude"
        "codex" -> "Codex"
        "pi" -> "Pi"
        else -> task.runtime
    }
    val at = wireInstantOrNull(task.finishedAt) ?: wireInstantOrNull(task.startedAt) ?: wireInstantOrNull(task.createdAt)
    val body = listOfNotNull(stringResource(taskStateText(task.state)), at?.let { relativeTime(it, now) })
    MoreRow(runtime, body.joinToString(" · "))
}

@Composable
private fun boxName(box: DevBox): String = box.name.trim().ifEmpty { stringResource(R.string.devbox_unnamed) }

@Composable
private fun sizeText(preset: String): String {
    val size = when (preset) {
        "small" -> stringResource(R.string.devbox_size_small)
        "medium" -> stringResource(R.string.devbox_size_medium)
        "large" -> stringResource(R.string.devbox_size_large)
        "xlarge" -> stringResource(R.string.devbox_size_xlarge)
        else -> preset
    }
    return stringResource(R.string.devbox_size, size)
}

@StringRes
private fun stateText(state: DevBoxState): Int = when (state) {
    DevBoxState.UNPROVISIONED -> R.string.devbox_state_unprovisioned
    DevBoxState.PROVISIONING -> R.string.devbox_state_provisioning
    DevBoxState.READY -> R.string.devbox_state_ready
    DevBoxState.SLEEPING -> R.string.devbox_state_sleeping
    DevBoxState.STOPPED -> R.string.devbox_state_stopped
    DevBoxState.FAILED -> R.string.devbox_state_failed
    DevBoxState.UNKNOWN -> R.string.devbox_state_unknown
}

@StringRes
private fun taskStateText(state: String): Int = when (state) {
    "queued" -> R.string.devbox_task_queued
    "running" -> R.string.devbox_task_running
    "succeeded" -> R.string.devbox_task_succeeded
    "failed" -> R.string.devbox_task_failed
    "cancelled" -> R.string.devbox_task_cancelled
    "interrupted" -> R.string.devbox_task_interrupted
    else -> R.string.devbox_state_unknown
}

@StringRes
private fun sendingText(action: DevBoxAction, state: DevBoxState): Int = when (action) {
    DevBoxAction.WAKE -> if (state == DevBoxState.STOPPED) R.string.devbox_sending_start else R.string.devbox_sending_wake
    DevBoxAction.SLEEP -> R.string.devbox_sending_sleep
    DevBoxAction.STOP -> R.string.devbox_sending_stop
}

@StringRes
private fun noteText(kind: ControlNote.Kind): Int = when (kind) {
    ControlNote.Kind.ON -> R.string.devbox_note_on
    ControlNote.Kind.ASLEEP -> R.string.devbox_note_asleep
    ControlNote.Kind.OFF -> R.string.devbox_note_off
    ControlNote.Kind.TAKEN -> R.string.devbox_note_taken
    ControlNote.Kind.STARTING -> R.string.devbox_note_starting
    ControlNote.Kind.STILL_STARTING -> R.string.devbox_note_still_starting
    ControlNote.Kind.START_FAILED -> R.string.devbox_note_start_failed
    ControlNote.Kind.KEPT -> R.string.devbox_note_kept
    ControlNote.Kind.CHANGED -> R.string.devbox_note_changed
    ControlNote.Kind.BUSY -> R.string.devbox_note_busy
    ControlNote.Kind.CAPACITY -> R.string.devbox_note_capacity
    ControlNote.Kind.UNAVAILABLE -> R.string.devbox_note_unavailable
    ControlNote.Kind.UNKNOWN -> R.string.devbox_note_unknown
    ControlNote.Kind.NOT_SENT -> R.string.devbox_note_not_sent
    ControlNote.Kind.LIMITED -> R.string.devbox_note_limited
    ControlNote.Kind.DENIED -> R.string.devbox_note_denied
    ControlNote.Kind.GONE -> R.string.devbox_note_gone
    ControlNote.Kind.REFUSED -> R.string.devbox_note_refused
}
