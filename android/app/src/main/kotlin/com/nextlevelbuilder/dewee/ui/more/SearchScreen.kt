package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.SearchHit
import com.nextlevelbuilder.dewee.core.SearchScope
import com.nextlevelbuilder.dewee.core.SearchSection
import com.nextlevelbuilder.dewee.core.SearchSectionStatus
import com.nextlevelbuilder.dewee.core.SearchSegment
import com.nextlevelbuilder.dewee.more.SearchStore
import com.nextlevelbuilder.dewee.more.route
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.stacksPairs

/** Search over what this member may open. The server decides what is found; nothing is searched here. */
@Composable
fun SearchScreen(store: SearchStore, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val shown by store.results.shown.collectAsStateWithLifecycle()
    MoreDetail(stringResource(R.string.more_search), onBack) {
        SearchField(
            initial = shown?.choice?.q.orEmpty(),
            label = stringResource(R.string.more_search_label),
            hint = stringResource(R.string.more_search_hint),
            onSearch = store::search,
        )
        val current = shown ?: return@MoreDetail
        val state by current.live.state.collectAsStateWithLifecycle()
        val isRefreshing by current.live.isRefreshing.collectAsStateWithLifecycle()
        if (isRefreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
        LoadStateView(state, emptyTitle = "", emptyBody = "", onRetry = current.live::refresh) { sections ->
            LazyColumn(Modifier.fillMaxSize()) {
                sections.forEach { section -> section(section, store, isRefreshing, onOpen) }
            }
        }
    }
}

/**
 * The search box of a screen. It keeps what was typed when the device is turned, and says why
 * nothing was searched instead of doing nothing.
 */
@Composable
internal fun SearchField(initial: String, label: String, hint: String, onSearch: (String) -> Boolean) {
    var text by rememberSaveable { mutableStateOf(initial) }
    var isRefused by rememberSaveable { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val search = {
        isRefused = !onSearch(text)
        if (!isRefused) focus.clearFocus()
    }
    val stacks = stacksPairs()
    val button = @Composable { TextButton(onClick = search) { Text(stringResource(R.string.more_search_action)) } }
    OutlinedTextField(
        value = text,
        onValueChange = {
            text = it
            isRefused = false
        },
        label = { Text(label) },
        supportingText = { Text(hint, Modifier.semantics { liveRegion = LiveRegionMode.Polite }) },
        isError = isRefused,
        singleLine = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { search() }),
        trailingIcon = if (stacks) null else button,
        modifier = Modifier.fillMaxWidth().padding(16.dp),
    )
    // Large text needs the whole width of the field for the words.
    if (stacks) Box(Modifier.padding(horizontal = 8.dp)) { button() }
}

private fun LazyListScope.section(section: SearchSection, store: SearchStore, isRefreshing: Boolean, onOpen: (AppRoute) -> Unit) {
    val scope = section.scope
    item(key = "heading:$scope") {
        val name = stringResource(scopeLabel(scope))
        Text(
            text = when {
                !section.status.hasResults -> name
                section.totalCapped -> stringResource(R.string.more_search_section_capped, name, section.total)
                else -> stringResource(R.string.more_search_section_total, name, section.total)
            },
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp).semantics { heading() },
        )
    }
    sectionNote(section)?.let { note ->
        item(key = "note:$scope") { Supporting(stringResource(note), Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
    }
    items(section.results, key = { "$scope:${it.kind}:${it.id}" }) { HitRow(it, onOpen) }
    if (store.canShowMore(section)) {
        item(key = "more:$scope") {
            TextButton(onClick = { store.showMore(scope) }, enabled = !isRefreshing, modifier = Modifier.padding(horizontal = 4.dp)) {
                Text(stringResource(R.string.more_show_more))
            }
        }
    }
}

@Composable
private fun HitRow(hit: SearchHit, onOpen: (AppRoute) -> Unit) {
    val route = hit.target?.route
    val open: (() -> Unit)? = route?.let { { onOpen(it) } }
    Column {
        MoreRowText(highlighted(hit.title), highlighted(hit.snippet).takeIf { it.isNotBlank() }, onClick = open)
        if (route == null) {
            // A kind this build has no screen for is named as such instead of being a dead row.
            Supporting(
                stringResource(R.string.more_search_cannot_open),
                Modifier.padding(start = 16.dp, end = 16.dp, bottom = 8.dp),
            )
        }
    }
}

@Composable
private fun highlighted(segments: List<SearchSegment>): AnnotatedString = buildAnnotatedString {
    segments.forEach { segment ->
        if (segment.match) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(segment.text) } else append(segment.text)
    }
}

@StringRes
private fun scopeLabel(scope: SearchScope): Int = when (scope) {
    SearchScope.KNOWLEDGE -> R.string.more_knowledge
    SearchScope.TASKS -> R.string.more_search_tasks
    SearchScope.TEAM_TASKS -> R.string.more_search_team_tasks
    SearchScope.AGENTS, SearchScope.UNKNOWN -> R.string.more_agents
}

@StringRes
private fun sectionNote(section: SearchSection): Int? = when (section.status) {
    SearchSectionStatus.OK -> R.string.more_search_none.takeIf { section.results.isEmpty() }
    SearchSectionStatus.PARTIAL -> R.string.more_search_partial
    SearchSectionStatus.FORBIDDEN -> R.string.more_search_forbidden
    SearchSectionStatus.OFF -> R.string.more_search_off
    SearchSectionStatus.TIMEOUT, SearchSectionStatus.ERROR -> R.string.more_search_failed
}
