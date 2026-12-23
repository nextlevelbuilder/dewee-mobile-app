package com.nextlevelbuilder.dewee.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatFailure
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionSummary
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.navigation.ShellNavigator

/** The member's own chats: the root of the Chats tab, under the shell's header. */
@Composable
fun ChatsScreen(store: ChatStore, onOpen: (AppRoute) -> Unit, onAccessRetry: () -> Unit) {
    val state by store.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.ensureLoaded() }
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
            onOpen = { onOpen(AppRoute.Chat(it.key)) },
            onNewChat = { store.newConversation()?.let { onOpen(AppRoute.NewChat(it.id)) } },
            onRefresh = store::refresh,
        )
    }
}

/** An open chat, or a new one that has no session key yet. */
@Composable
fun ChatRoute(store: ChatStore, route: AppRoute, navigator: ShellNavigator) {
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
        // After a relaunch the unsent chat is gone with its process: start a fresh one in its place.
        LaunchedEffect(state.access) {
            store.newConversation()?.let { navigator.replace(route, AppRoute.NewChat(it.id)) }
        }
        DetailHeader(stringResource(R.string.chat_new), back, stringResource(R.string.chat_back))
        ChatsScreen(store, onOpen = { navigator.replace(route, it) }, onAccessRetry = {})
        return
    }
    key(conversation) {
        ChatScreen(
            conversation = conversation,
            onBack = back,
            onNewChat = { store.newConversation()?.let { navigator.replace(route, AppRoute.NewChat(it.id)) } },
            // A new chat named by the Gateway reopens under its key after a relaunch.
            onSessionKey = { key -> if (route is AppRoute.NewChat) navigator.replace(route, AppRoute.Chat(key)) },
        )
    }
}

@Composable
private fun ChatList(
    state: ChatStore.State,
    onOpen: (ChatSessionSummary) -> Unit,
    onNewChat: () -> Unit,
    onRefresh: () -> Unit,
) {
    Column(Modifier.fillMaxSize()) {
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Button(onClick = onNewChat) { Text(stringResource(R.string.chat_new)) }
            OutlinedButton(onClick = onRefresh, enabled = !state.isRefreshing) {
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
            LazyColumn(Modifier.fillMaxSize()) {
                items(state.sessions, key = { it.key }) { session ->
                    val title = session.title.ifEmpty { stringResource(R.string.chat_untitled) }
                    val replying = session.key in state.running
                    ListItem(
                        headlineContent = { Text(title, maxLines = 2) },
                        supportingContent = if (replying) {
                            { Text(stringResource(R.string.chat_replying)) }
                        } else {
                            null
                        },
                        modifier = Modifier.clickable(onClickLabel = stringResource(R.string.chat_open)) { onOpen(session) },
                    )
                    HorizontalDivider()
                }
            }
        }
    }
}

@Composable
private fun ChatScreen(
    conversation: ChatConversation,
    onBack: () -> Unit,
    onNewChat: () -> Unit,
    onSessionKey: (String) -> Unit,
) {
    val state by conversation.state.collectAsStateWithLifecycle()
    LaunchedEffect(conversation) {
        if (!conversation.state.value.historyLoaded) conversation.loadHistory()
    }
    LaunchedEffect(state.sessionKey) { state.sessionKey?.let(onSessionKey) }

    val listState = rememberLazyListState()
    val last = state.messages.lastOrNull()
    LaunchedEffect(state.messages.size, last?.content?.length) {
        if (state.messages.isNotEmpty()) listState.scrollToItem(state.messages.lastIndex)
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        DetailHeader(state.title.ifEmpty { stringResource(R.string.chat_new) }, onBack, stringResource(R.string.chat_back))
        LazyColumn(
            state = listState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (state.messages.isEmpty()) {
                item {
                    Text(
                        text = stringResource(
                            if (state.phase == ChatConversation.Phase.LOADING_HISTORY) R.string.chat_loading_history else R.string.chat_empty_hint,
                        ),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            items(state.messages, key = { it.id }) { message -> MessageBubble(message) }
        }
        state.failure?.let { failure ->
            FailureBanner(
                message = stringResource(failureMessage(failure.kind)),
                requestId = failure.requestId,
                actionLabel = when {
                    failure.canRetry -> stringResource(retryLabel(failure.recovery))
                    failure.kind == ChatFailure.Kind.CHECK_CHATS -> stringResource(R.string.chat_check_chats)
                    failure.kind == ChatFailure.Kind.START_NEW_CHAT -> stringResource(R.string.chat_new)
                    else -> null
                },
                onAction = when {
                    failure.canRetry -> conversation::retry
                    failure.kind == ChatFailure.Kind.CHECK_CHATS -> onBack
                    failure.kind == ChatFailure.Kind.START_NEW_CHAT -> onNewChat
                    else -> null
                },
                onDismiss = conversation::dismissFailure,
            )
        }
        Composer(state, onDraft = conversation::updateDraft, onSend = conversation::send, onStop = conversation::stop)
    }
}

@Composable
private fun MessageBubble(message: ChatMessage) {
    val isUser = message.role == ChatMessage.Role.USER
    val who = stringResource(if (isUser) R.string.chat_you else R.string.chat_agent)
    val status = when (message.delivery) {
        ChatMessage.Delivery.STOPPED -> stringResource(R.string.chat_stopped)
        ChatMessage.Delivery.NOT_CONFIRMED -> stringResource(R.string.chat_not_confirmed)
        else -> null
    }
    val text = if (message.delivery == ChatMessage.Delivery.STREAMING && message.content.isEmpty()) {
        stringResource(R.string.chat_working)
    } else {
        message.content
    }
    // Replies are Markdown; the person's own text is shown as typed.
    val blocks = remember(text, isUser) { if (isUser) null else MarkdownBlock.split(text) }
    val spokenText = remember(text, isUser) { if (isUser) text else MarkdownBlock.plainText(text) }
    val spoken = listOfNotNull("$who: $spokenText", status).joinToString(". ")
    // The bubble is read as one sentence, so its links and copy buttons are offered as actions.
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    val links = remember(blocks) { blocks?.let(::markdownLinks).orEmpty() }
    val codes = remember(blocks) { blocks.orEmpty().filterIsInstance<MarkdownBlock.Code>() }
    val copyLabel = stringResource(R.string.chat_copy_code)
    val actions = links.map { (label, address) ->
        CustomAccessibilityAction(stringResource(R.string.chat_open_link, label)) {
            openSafeLink(uriHandler, address)
            true
        }
    } + codes.map { code ->
        CustomAccessibilityAction(code.language?.let { "$copyLabel: $it" } ?: copyLabel) {
            copyCode(context, copyLabel, code.code)
            true
        }
    }
    Column(
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = spoken
            if (actions.isNotEmpty()) customActions = actions
        },
        horizontalAlignment = if (isUser) Alignment.End else Alignment.Start,
    ) {
        Surface(
            color = if (isUser) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
            contentColor = if (isUser) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
            shape = MaterialTheme.shapes.large,
            modifier = Modifier.widthIn(max = 560.dp),
        ) {
            if (blocks == null) {
                Text(text = text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(12.dp))
            } else {
                MarkdownText(blocks, uriHandler, Modifier.padding(12.dp))
            }
        }
        if (status != null) {
            Text(
                text = status,
                style = MaterialTheme.typography.labelMedium,
                color = if (message.delivery == ChatMessage.Delivery.NOT_CONFIRMED) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}

@Composable
private fun Composer(state: ChatConversation.State, onDraft: (String) -> Unit, onSend: () -> Unit, onStop: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(8.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        OutlinedTextField(
            value = state.draft,
            onValueChange = onDraft,
            label = { Text(stringResource(R.string.chat_message_label)) },
            maxLines = 6,
            modifier = Modifier.weight(1f),
        )
        if (state.isRunning) {
            Button(onClick = onStop, enabled = state.phase == ChatConversation.Phase.STREAMING) {
                Text(stringResource(if (state.phase == ChatConversation.Phase.STOPPING) R.string.chat_stopping else R.string.chat_stop))
            }
        } else {
            Button(onClick = onSend, enabled = state.canSend) { Text(stringResource(R.string.chat_send)) }
        }
    }
}

@StringRes
private fun failureMessage(kind: ChatFailure.Kind): Int = when (kind) {
    ChatFailure.Kind.OFFLINE -> R.string.chat_failure_offline
    ChatFailure.Kind.ACCESS_ENDED -> R.string.chat_failure_access_ended
    ChatFailure.Kind.RATE_LIMITED -> R.string.chat_failure_rate_limited
    ChatFailure.Kind.UNKNOWN_OUTCOME -> R.string.chat_failure_unknown_outcome
    ChatFailure.Kind.REPLY_FAILED -> R.string.chat_failure_reply_failed
    ChatFailure.Kind.START_NEW_CHAT -> R.string.chat_failure_start_new_chat
    ChatFailure.Kind.PROVIDER_SETTINGS -> R.string.chat_failure_provider_settings
    ChatFailure.Kind.STOP_UNCONFIRMED -> R.string.chat_failure_stop_unconfirmed
    ChatFailure.Kind.HISTORY_UNAVAILABLE -> R.string.chat_failure_history_unavailable
    ChatFailure.Kind.CHECK_CHATS -> R.string.chat_failure_check_chats
}

@StringRes
private fun retryLabel(recovery: ChatFailure.Recovery): Int = when (recovery) {
    is ChatFailure.Recovery.Resend -> R.string.chat_retry_send
    is ChatFailure.Recovery.Reconcile -> R.string.chat_retry_check
    ChatFailure.Recovery.StopAgain -> R.string.chat_retry_stop
    ChatFailure.Recovery.ReloadHistory -> R.string.chat_retry_reload
    ChatFailure.Recovery.None -> R.string.action_retry
}
