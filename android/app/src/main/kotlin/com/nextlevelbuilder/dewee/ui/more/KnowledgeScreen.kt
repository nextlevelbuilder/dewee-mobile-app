package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import com.nextlevelbuilder.dewee.core.FeatureState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.material3.OutlinedButton
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.KnowledgeDocument
import com.nextlevelbuilder.dewee.core.KnowledgeFilter
import com.nextlevelbuilder.dewee.core.KnowledgeQuery
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.KnowledgePages
import com.nextlevelbuilder.dewee.more.KnowledgeScope
import com.nextlevelbuilder.dewee.more.KnowledgeStore
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.MarkdownText
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.chat.rememberLinkOpener
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/**
 * The documents this member may read: every one by group, or those that match a search. Above them,
 * adding one, which also someone who may not browse them can do.
 */
@Composable
fun KnowledgeScreen(
    store: KnowledgeStore,
    canBrowse: Boolean,
    add: FeatureState,
    onSignIn: () -> Unit,
    onOpen: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val list by store.list.shown.collectAsStateWithLifecycle()
    val found by store.results.shown.collectAsStateWithLifecycle()
    LaunchedEffect(store, canBrowse) { if (canBrowse && store.list.shown.value == null) store.show(KnowledgeScope()) }
    var askSignIn by rememberSaveable { mutableStateOf(false) }
    if (askSignIn) SignInAgainDialog(onDismiss = { askSignIn = false }, onSignIn = onSignIn)
    MoreDetail(stringResource(R.string.more_knowledge), onBack) {
        if (add == FeatureState.ON || add == FeatureState.SCOPE_REQUIRED) {
            OutlinedButton(
                onClick = { if (add == FeatureState.ON) onOpen(MoreRoute.NewDocument) else askSignIn = true },
                modifier = Modifier.padding(horizontal = 16.dp),
            ) { Text(stringResource(R.string.document_add)) }
        }
        if (!canBrowse) {
            Supporting(stringResource(R.string.document_add_only), Modifier.padding(16.dp))
            return@MoreDetail
        }
        SearchField(
            initial = found?.choice?.query.orEmpty(),
            label = stringResource(R.string.more_knowledge_search),
            hint = stringResource(R.string.more_knowledge_search_hint),
        ) { text ->
            // Searching for nothing goes back to the whole list.
            if (text.isBlank()) store.results.clear() else KnowledgeQuery.of(text)?.let(store.results::choose) ?: return@SearchField false
            true
        }
        val results = found
        if (results == null) {
            TextButton(onClick = { onOpen(MoreRoute.Entities) }, modifier = Modifier.padding(horizontal = 4.dp)) {
                Text(stringResource(R.string.entities_title))
            }
        }
        if (results != null) {
            TextButton(onClick = store.results::clear, modifier = Modifier.padding(horizontal = 4.dp)) { Text(stringResource(R.string.more_knowledge_all)) }
            val state by results.live.state.collectAsStateWithLifecycle()
            LoadStateView(
                state,
                emptyTitle = stringResource(R.string.more_knowledge_no_match_title),
                emptyBody = stringResource(R.string.more_knowledge_no_match_body),
                onRetry = results.live::refresh,
            ) { hits ->
                LazyColumn(Modifier.fillMaxSize()) { items(hits, key = { it.document.id }) { DocumentRow(it.document, onOpen) } }
            }
            return@MoreDetail
        }
        val shown = list ?: return@MoreDetail
        Choices(
            listOf(
                null to stringResource(R.string.more_knowledge_filter_all),
                KnowledgeFilter.SHARED to stringResource(R.string.more_knowledge_filter_shared),
                KnowledgeFilter.TEAM to stringResource(R.string.more_knowledge_filter_team),
                KnowledgeFilter.PERSONAL to stringResource(R.string.more_knowledge_filter_personal),
            ),
            shown.choice.filter,
            Modifier.padding(horizontal = 16.dp),
        ) { store.show(KnowledgeScope(it)) }
        Documents(store, shown.live, onOpen)
    }
}

@Composable
private fun Documents(store: KnowledgeStore, live: LiveRead<KnowledgePages>, onOpen: (AppRoute) -> Unit) {
    val state by live.state.collectAsStateWithLifecycle()
    val isRefreshing by live.isRefreshing.collectAsStateWithLifecycle()
    if (isRefreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
    LoadStateView(
        state,
        emptyTitle = stringResource(R.string.more_knowledge_empty_title),
        emptyBody = stringResource(R.string.more_knowledge_empty_body),
        onRetry = live::refresh,
    ) { pages ->
        LazyColumn(Modifier.fillMaxSize()) {
            items(pages.documents, key = { it.id }) { DocumentRow(it, onOpen) }
            if (pages.hasMore) {
                item(key = "more") {
                    if (store.canLoadMore) {
                        TextButton(onClick = store::loadMore, enabled = !isRefreshing, modifier = Modifier.padding(horizontal = 4.dp)) {
                            Text(stringResource(R.string.more_show_more))
                        }
                    } else {
                        Note(stringResource(R.string.more_knowledge_narrow))
                    }
                }
            }
        }
    }
}

@Composable
private fun DocumentRow(document: KnowledgeDocument, onOpen: (AppRoute) -> Unit) {
    val title = document.displayTitle.ifBlank { stringResource(R.string.more_document_untitled) }
    MoreRow(title, document.summary) { onOpen(MoreRoute.Document(document.id)) }
}

/** One document, read when it is opened. Its text is untrusted: it is shown, and nothing in it runs. */
@Composable
fun DocumentScreen(session: WorkspaceSession, relay: WorkspaceDataRelay, id: String, onBack: () -> Unit) {
    val live = rememberLiveRead(session, id) { relay.knowledgeDocument(session.workspaceId, id) }
    val state by live.state.collectAsStateWithLifecycle()
    val title = (state as? LoadState.Content)?.value?.displayTitle.orEmpty().ifBlank { stringResource(R.string.more_document) }
    MoreDetail(title, onBack) {
        LiveReadView(live, emptyTitle = "", emptyBody = "") { document -> DocumentText(document) }
    }
}

@Composable
private fun DocumentText(document: KnowledgeDocument) {
    val content = document.content.orEmpty()
    val blocks = remember(content) { MarkdownBlock.split(content) }
    val onLink = rememberLinkOpener()
    val locale = appLocale()
    ScrollingText {
        wireInstantOrNull(document.updatedAt)?.let { Supporting(stringResource(R.string.more_document_updated, formatMoment(it, locale))) }
        if (document.summary.isNotBlank()) Supporting(document.summary)
        if (content.isBlank()) {
            // Files such as pictures have a record but no text of their own.
            Text(stringResource(R.string.more_document_no_text))
        } else {
            MarkdownText(blocks, onLink)
        }
        if (document.path.isNotBlank()) TechnicalDetails(document.path)
    }
}
