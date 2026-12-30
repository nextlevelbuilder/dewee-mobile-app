package com.nextlevelbuilder.dewee.ui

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
import androidx.compose.material3.ListItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatAgent
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.core.ChatSessionSummary
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator
import com.nextlevelbuilder.dewee.ui.chat.ChatScreen
import java.time.Instant

/** The member's own chats: the root of the Chats tab, under the shell's header. */
@Composable
fun ChatsScreen(store: ChatStore, onOpen: (AppRoute) -> Unit, onAccessRetry: () -> Unit, onRooms: (() -> Unit)? = null) {
    val state by store.state.collectAsStateWithLifecycle()
    val agents by store.agents.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.ensureLoaded() }
    // Only to say who a chat is with; the list does not wait for it.
    LaunchedEffect(store, state.access) { if (state.access == ChatStore.Access.Ready) store.loadAgents() }
    when (val access = state.access) {
        ChatStore.Access.Loading -> LoadingView()
        is ChatStore.Access.Offline -> StatusMessage(
            title = stringResource(R.string.state_offline_title),
            body = stringResource(R.string.state_offline_body),
            requestId = access.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = store::reload,
        )
        is ChatStore.Access.Revoked -> StatusMessage(
            title = stringResource(R.string.chat_revoked_title),
            body = stringResource(R.string.chat_revoked_body),
            requestId = access.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = {
                store.reload()
                onAccessRetry()
            },
        )
        is ChatStore.Access.Failed -> StatusMessage(
            title = stringResource(R.string.state_error_title),
            body = stringResource(R.string.chat_load_failed_body),
            requestId = access.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = store::reload,
        )
        ChatStore.Access.Ready -> ChatList(
            state = state,
            agents = agents,
            onOpen = onOpen,
            onNewChat = { store.newConversation()?.let { onOpen(AppRoute.NewChat(it.id)) } },
            onRefresh = store::refresh,
            onRooms = onRooms,
        )
    }
}

/** An open chat, or a new one that has no session key yet. */
@Composable
fun ChatRoute(store: ChatStore, workspaceName: String, route: AppRoute, navigator: ShellNavigator, onSignIn: () -> Unit) {
    val state by store.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.ensureLoaded() }
    // A key opens at once; a new chat needs the list read first, because only then may one start.
    val conversation = when (route) {
        is AppRoute.Chat ->
            store.conversation(route.sessionKey, state.sessions.firstOrNull { it.key == route.sessionKey }?.title.orEmpty())
        is AppRoute.NewChat -> store.conversationById(route.localId)
        else -> null
    }
    val back: () -> Unit = { navigator.back() }
    if (conversation == null) {
        // It was asked for from an agent, or the unsent chat is gone with its process: start one in its place.
        LaunchedEffect(state.access) {
            store.newConversation((route as? AppRoute.NewChat)?.agentKey)?.let { navigator.replace(route, AppRoute.NewChat(it.id)) }
        }
        DetailHeader(stringResource(R.string.chat_new), back, stringResource(R.string.chat_back))
        ChatsScreen(store, onOpen = { navigator.replace(route, it) }, onAccessRetry = {})
        return
    }
    key(conversation) {
        ChatScreen(
            store = store,
            conversation = conversation,
            workspaceName = workspaceName,
            onBack = back,
            onNewChat = { store.newConversation()?.let { navigator.replace(route, AppRoute.NewChat(it.id)) } },
            // A new chat named by the Gateway reopens under its key after a relaunch.
            onSessionKey = { key -> if (route is AppRoute.NewChat) navigator.replace(route, AppRoute.Chat(key)) },
            onSignIn = onSignIn,
        )
    }
}

@Composable
private fun ChatList(
    state: ChatStore.State,
    agents: ChatStore.Agents,
    onOpen: (AppRoute) -> Unit,
    onNewChat: () -> Unit,
    onRefresh: () -> Unit,
    onRooms: (() -> Unit)?,
) {
    val now by rememberNow()
    Column(Modifier.fillMaxSize()) {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Button(onClick = onNewChat) { Text(stringResource(R.string.chat_new)) }
            onRooms?.let { open -> TextButton(onClick = open) { Text(stringResource(R.string.rooms_title)) } }
            TextButton(onClick = onRefresh, enabled = !state.isRefreshing) {
                Text(stringResource(if (state.isRefreshing) R.string.chat_refreshing else R.string.chat_refresh))
            }
        }
        state.listFailure?.let { failure ->
            FailureBanner(
                message = stringResource(R.string.chat_list_refresh_failed),
                requestId = failure.requestId,
                actionLabel = stringResource(R.string.action_retry),
                onAction = onRefresh,
            )
        }
        if (state.sessions.isEmpty()) {
            StatusMessage(
                title = stringResource(R.string.chats_empty_title),
                body = stringResource(R.string.chats_empty_body),
                actionLabel = stringResource(R.string.chat_new),
                onAction = onNewChat,
            )
        } else {
            HorizontalDivider()
            LazyColumn(Modifier.fillMaxSize()) {
                items(state.sessions, key = { it.key }) { ChatRow(it, it.key in state.running, agents, now, onOpen) }
            }
        }
    }
}

/** The title says what a chat is about; under it, who it is with unless that is Super Agent, and when it moved. */
@Composable
private fun ChatRow(session: ChatSessionSummary, isReplying: Boolean, agents: ChatStore.Agents, now: Instant, onOpen: (AppRoute) -> Unit) {
    val route = AppRoute.Chat(session.key)
    val details = listOfNotNull(
        (ChatAgent.of(session.agentKey, agents) as? ChatAgent.Named)?.name,
        if (isReplying) stringResource(R.string.chat_replying) else wireInstantOrNull(session.updatedAt)?.let { relativeTime(it, now) },
    ).joinToString(" · ")
    ListItem(
        headlineContent = {
            Text(session.title.ifEmpty { stringResource(R.string.chat_untitled) }, maxLines = titleLines(), overflow = TextOverflow.Ellipsis)
        },
        supportingContent = if (details.isEmpty()) null else ({ Text(details) }),
        colors = openRowColors(route),
        modifier = Modifier.opens(route, stringResource(R.string.chat_open), onOpen),
    )
    HorizontalDivider()
}
