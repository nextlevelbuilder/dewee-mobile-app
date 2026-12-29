package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.ActivityOutcome
import com.nextlevelbuilder.dewee.core.ActivityRow
import com.nextlevelbuilder.dewee.core.Trace
import com.nextlevelbuilder.dewee.core.TraceSpan
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.ActivityStore
import com.nextlevelbuilder.dewee.more.formatCount
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.more.formatMoney
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/** A server's machine name such as `agent.created`, as words. */
internal fun machineWords(value: String): String =
    value.replace('.', ' ').replace('_', ' ').trim().replaceFirstChar { it.uppercase() }

@Composable
fun ActivityScreen(store: ActivityStore, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    MoreDetail(stringResource(R.string.activity_title), onBack) {
        LiveReadView(store.log, stringResource(R.string.activity_empty_title), stringResource(R.string.activity_empty_body)) { log ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(log.rows) { ActivityItem(it, onOpen) }
                item {
                    if (log.isIncomplete) Note(stringResource(R.string.activity_incomplete))
                    if (log.unreadable > 0) Note(stringResource(R.string.activity_unreadable))
                    if (log.hasMore) {
                        OutlinedButton(onClick = store::older, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                            Text(stringResource(R.string.activity_older))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ActivityItem(row: ActivityRow, onOpen: (AppRoute) -> Unit) {
    val outcome = stringResource(
        when (row.outcome) {
            ActivityOutcome.SUCCEEDED -> R.string.activity_succeeded
            ActivityOutcome.FAILED -> R.string.activity_failed
            ActivityOutcome.DENIED -> R.string.activity_denied
            ActivityOutcome.UNKNOWN -> R.string.activity_unknown
        },
    )
    val who = row.actors.mapNotNull { it.name?.takeIf(String::isNotBlank) }.joinToString(" → ")
    val at = wireInstantOrNull(row.at)?.let { formatMoment(it, appLocale()) }
    val trace = row.traceId
    val lines = listOfNotNull(
        listOfNotNull(outcome, at).joinToString(" · "),
        who.ifEmpty { null },
        stringResource(R.string.activity_see_trace).takeIf { trace != null },
    )
    MoreRow(machineWords(row.action), lines.joinToString("\n"), onClick = trace?.let { { onOpen(MoreRoute.Trace(it)) } })
}

/** What one run did, call by call. */
@Composable
fun TraceScreen(session: WorkspaceSession, relay: WorkspaceDataRelay, id: String, onBack: () -> Unit) {
    val trace = rememberLiveRead(session, id) { relay.trace(session.workspaceId, id) }
    val state by trace.state.collectAsStateWithLifecycle()
    LaunchedEffect(trace) { trace.ensureLoaded() }
    MoreDetail(stringResource(R.string.trace_title), onBack) {
        LoadStateView(state, stringResource(R.string.trace_title), stringResource(R.string.write_gone), onRetry = trace::refresh) {
            TraceContent(it)
        }
    }
}

@Composable
private fun TraceContent(trace: Trace) {
    val locale = appLocale()
    ScrollingText {
        trace.name?.let { Subheading(it) }
        trace.status?.let { ValueRow(stringResource(R.string.trace_status), statusWords(it)) }
        trace.startedAt?.let(::wireInstantOrNull)?.let { ValueRow(stringResource(R.string.trace_started), formatMoment(it, locale)) }
        trace.durationMs?.let { ValueRow(stringResource(R.string.trace_duration), duration(it)) }
        trace.cost?.let { ValueRow(stringResource(R.string.trace_cost), formatMoney(it, "USD", locale)) }
        trace.inputTokens?.let { ValueRow(stringResource(R.string.trace_input), formatCount(it, locale)) }
        trace.outputTokens?.let { ValueRow(stringResource(R.string.trace_output), formatCount(it, locale)) }
        Subheading(stringResource(R.string.trace_steps))
        if (trace.spans.rows.isEmpty()) Text(stringResource(R.string.trace_no_steps))
        nested(trace.spans.rows).forEach { (span, depth) ->
            val name = span.toolName ?: span.model ?: span.name
            val body = listOf(spanType(span.type), statusWords(span.status), duration(span.durationMs)).joinToString(" · ")
            MoreRow(name, body, inset = (minOf(depth, MAX_INDENT) * INDENT).dp)
        }
        if (trace.spans.unreadable > 0) Supporting(stringResource(R.string.activity_unreadable))
    }
}

private const val INDENT = 16
private const val MAX_INDENT = 4

/** Each step under the one that started it. A step whose parent is not there stands at the top. */
internal fun nested(spans: List<TraceSpan>): List<Pair<TraceSpan, Int>> {
    val ids = spans.mapTo(mutableSetOf()) { it.id }
    val children = spans.groupBy { it.parentId?.takeIf { parent -> parent in ids && parent != it.id } }
    val seen = mutableSetOf<String>()
    val ordered = mutableListOf<Pair<TraceSpan, Int>>()
    fun add(span: TraceSpan, depth: Int) {
        if (!seen.add(span.id)) return
        ordered += span to depth
        children[span.id].orEmpty().forEach { add(it, depth + 1) }
    }
    children[null].orEmpty().forEach { add(it, 0) }
    // Steps that only point at each other have no top; they are still shown.
    spans.forEach { add(it, 0) }
    return ordered
}

@Composable
private fun spanType(type: String): String = when (type) {
    "llm_call" -> stringResource(R.string.trace_type_model)
    "tool_call" -> stringResource(R.string.trace_type_tool)
    else -> machineWords(type)
}

@Composable
private fun statusWords(status: String): String = when (status) {
    "ok", "success", "succeeded", "completed" -> stringResource(R.string.activity_succeeded)
    "error", "failed" -> stringResource(R.string.activity_failed)
    "running" -> stringResource(R.string.trace_running)
    else -> machineWords(status)
}

@Composable
private fun duration(milliseconds: Double): String = if (milliseconds < 1000) {
    stringResource(R.string.trace_milliseconds, milliseconds.toLong().toInt())
} else {
    stringResource(R.string.trace_seconds, String.format(appLocale(), "%.1f", milliseconds / 1000))
}

/** The people, places and things the knowledge graph holds, all or by name. */
@Composable
fun EntitiesScreen(session: WorkspaceSession, relay: WorkspaceDataRelay, onBack: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    val entities = rememberLiveRead(session, query) { relay.knowledgeEntities(session.workspaceId, query.ifEmpty { null }) }
    val state by entities.state.collectAsStateWithLifecycle()
    LaunchedEffect(entities) { entities.ensureLoaded() }
    MoreDetail(stringResource(R.string.entities_title), onBack) {
        SearchField(initial = query, label = stringResource(R.string.entities_search), hint = stringResource(R.string.entities_hint)) { text ->
            val asked = text.trim()
            if (asked.codePointCount(0, asked.length) > 200) return@SearchField false
            query = asked
            true
        }
        LoadStateView(state, stringResource(R.string.entities_title), stringResource(R.string.entities_empty), onRetry = entities::refresh) { list ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(list.entities) { entity ->
                    val lines = listOfNotNull(
                        entity.entityType.takeIf { it.isNotBlank() }?.let(::machineWords),
                        entity.description.takeIf { it.isNotBlank() },
                    )
                    MoreRow(entity.name, lines.joinToString("\n"))
                }
                item { if (list.entities.isEmpty()) Note(stringResource(R.string.entities_empty)) }
            }
        }
    }
}
