package com.nextlevelbuilder.dewee.ui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatFailure
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionSummary
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.Workspace

/** The open chat survives process death as its session key, or this marker for the unsent new chat. */
private const val NEW_CHAT_ROUTE = "new"

/** The Chats tab: the member's own chats in one workspace, and the open chat. */
@Composable
fun ChatsScreen(store: ChatStore) {
    val state by store.state.collectAsStateWithLifecycle()
    LaunchedEffect(store) { store.ensureLoaded() }
    var openChat by rememberSaveable { mutableStateOf<String?>(null) }

    val conversation = remember(openChat, state.access, state.workspace?.id) {
        val target = openChat
        when {
            target == null || state.access != ChatStore.Access.Ready -> null
            target == NEW_CHAT_ROUTE -> store.newConversation()
            else -> store.conversation(target, state.sessions.firstOrNull { it.key == target }?.title.orEmpty())
        }
    }

    if (conversation != null) {
        ChatScreen(
            conversation = conversation,
            onBack = { openChat = null },
            onNewChat = { openChat = NEW_CHAT_ROUTE },
            // A new chat named by the Gateway reopens under its key after a relaunch.
            onSessionKey = { key -> if (openChat == NEW_CHAT_ROUTE) openChat = key },
        )
        return
    }

    when (val access = state.access) {
        ChatStore.Access.Loading -> LoadingView()
        ChatStore.Access.NoWorkspace -> StatusMessage(
            title = stringResource(R.string.empty_workspaces_title),
            body = stringResource(R.string.empty_workspaces_body),
            actionLabel = stringResource(R.string.action_retry),
            onAction = store::reload,
        )
        is ChatStore.Access.Unavailable -> StatusMessage(
            title = stringResource(R.string.feature_unavailable_title),
            body = stringResource(unavailableReason(access.state)),
        )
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
            onAction = store::reload,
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
            onOpen = { openChat = it.key },
            onNewChat = { openChat = NEW_CHAT_ROUTE },
            onRefresh = store::refresh,
            onSelectWorkspace = store::selectWorkspace,
        )
    }
}

@Composable
private fun LoadingView() {
    Column(
        modifier = Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        CircularProgressIndicator()
        Text(stringResource(R.string.state_loading), modifier = Modifier.padding(top = 12.dp))
    }
}

@Composable
private fun ChatList(
    state: ChatStore.State,
    onOpen: (ChatSessionSummary) -> Unit,
    onNewChat: () -> Unit,
    onRefresh: () -> Unit,
    onSelectWorkspace: (String) -> Unit,
) {
    Column(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = stringResource(R.string.tab_chats),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.semantics { heading() },
            )
            state.workspace?.let { current ->
                WorkspaceSwitcher(current, state.workspaces, onSelectWorkspace)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onNewChat) { Text(stringResource(R.string.chat_new)) }
                OutlinedButton(onClick = onRefresh, enabled = !state.isRefreshing) {
                    Text(stringResource(if (state.isRefreshing) R.string.chat_refreshing else R.string.chat_refresh))
                }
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
private fun WorkspaceSwitcher(current: Workspace, workspaces: List<Workspace>, onSelect: (String) -> Unit) {
    if (workspaces.size < 2) {
        Text(
            text = stringResource(R.string.more_workspace, current.name),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    var expanded by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { expanded = true }) {
            Text(stringResource(R.string.chat_switch_workspace, current.name))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            workspaces.forEach { workspace ->
                val selected = workspace.id == current.id
                DropdownMenuItem(
                    text = {
                        Text(if (selected) stringResource(R.string.chat_workspace_current, workspace.name) else workspace.name)
                    },
                    onClick = {
                        expanded = false
                        onSelect(workspace.id)
                    },
                )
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
    BackHandler(onBack = onBack)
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
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_arrow_back), contentDescription = stringResource(R.string.chat_back))
            }
            Text(
                text = state.title.ifEmpty { stringResource(R.string.chat_new) },
                style = MaterialTheme.typography.titleLarge,
                maxLines = 2,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
        }
        HorizontalDivider()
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

/** One sentence, the request id to copy, and at most one next action. */
@Composable
private fun FailureBanner(
    message: String,
    requestId: String?,
    actionLabel: String?,
    onAction: (() -> Unit)?,
    onDismiss: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    Surface(color = MaterialTheme.colorScheme.errorContainer, contentColor = MaterialTheme.colorScheme.onErrorContainer) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(message, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
            if (requestId != null) {
                SelectionContainer {
                    Text(stringResource(R.string.state_request_id, requestId), style = MaterialTheme.typography.bodySmall)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (actionLabel != null && onAction != null) Button(onClick = onAction) { Text(actionLabel) }
                if (requestId != null) {
                    val label = stringResource(R.string.chat_copy_request_id)
                    TextButton(onClick = {
                        context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(label, requestId))
                    }) { Text(label) }
                }
                if (onDismiss != null) TextButton(onClick = onDismiss) { Text(stringResource(R.string.chat_dismiss)) }
            }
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
