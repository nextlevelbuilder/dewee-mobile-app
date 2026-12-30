package com.nextlevelbuilder.dewee.ui.chat

import androidx.activity.compose.LocalActivity
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SuggestionChip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.AnswerReport
import com.nextlevelbuilder.dewee.chat.ChatAgent
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.chat.ChatFailure
import com.nextlevelbuilder.dewee.chat.ChatFileOpener
import com.nextlevelbuilder.dewee.chat.ChatSetup
import com.nextlevelbuilder.dewee.chat.ChatStore
import com.nextlevelbuilder.dewee.chat.ChatSuggestion
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.chipRowSpacing
import kotlinx.coroutines.launch

/** One open chat: its messages, what its reply is doing, and the composer. */
@Composable
fun ChatScreen(
    store: ChatStore,
    conversation: ChatConversation,
    workspaceName: String,
    onBack: () -> Unit,
    onNewChat: () -> Unit,
    onSessionKey: (String) -> Unit,
    onSignIn: () -> Unit,
) {
    val state by conversation.state.collectAsStateWithLifecycle()
    val list by store.state.collectAsStateWithLifecycle()
    val agents by store.agents.collectAsStateWithLifecycle()
    val opening by store.fileOpener.state.collectAsStateWithLifecycle()
    val supports = store.tools.supports()
    val setup by conversation.setup.state.collectAsStateWithLifecycle()

    // Opening the chat and returning to the app both read what happened meanwhile.
    LifecycleStartEffect(conversation) {
        conversation.onShown()
        onStopOrDispose { conversation.onHidden() }
    }
    LaunchedEffect(store) { store.loadAgents() }
    LaunchedEffect(state.sessionKey) { state.sessionKey?.let(onSessionKey) }
    val activity = LocalActivity.current
    DisposableEffect(conversation) {
        // Leaving the chat drops a download; turning the device does not.
        onDispose { if (activity?.isChangingConfigurations != true) store.fileOpener.close() }
    }
    FileHandOver(store.fileOpener, opening)

    val session = list.sessions.firstOrNull { it.key == state.sessionKey }
    val agent = ChatAgent.of(state, session, agents)
    val agentName = when (agent) {
        ChatAgent.Super -> stringResource(R.string.chat_agent)
        is ChatAgent.Named -> agent.name
        ChatAgent.Unknown -> stringResource(R.string.chat_agent_unknown)
    }

    val onLink = rememberLinkOpener()
    var reportedAnswer by rememberSaveable { mutableStateOf<String?>(null) }

    Column(Modifier.fillMaxSize().imePadding()) {
        DetailHeader(state.title.ifEmpty { stringResource(R.string.chat_new) }, onBack, stringResource(R.string.chat_back))
        Messages(
            state = state,
            setup = setup,
            setupActions = setupCardActions(conversation, { store.tools.setup?.canUpload?.invoke() == true }, onSignIn),
            agentName = agentName,
            suggestions = ChatSuggestion.offers(state, isSuperAgent = agent == ChatAgent.Super),
            canOpenFiles = supports.chatFiles && state.sessionKey != null,
            opening = opening,
            actions = MessageActions(
                onLink = onLink,
                onQuote = conversation::quote,
                onReport = { reportedAnswer = AnswerReport.about(it.content).answer },
                onOpenFile = { ref, toSave -> state.sessionKey?.let { store.fileOpener.open(it, ref, toSave) } },
                onCancelFile = store.fileOpener::close,
            ),
            onSuggestion = conversation::useSuggestion,
            modifier = Modifier.weight(1f),
        )
        RunStatus(state, agentName, canLeave = supports.runsContinueAfterDisconnect)
        (opening as? ChatFileOpener.State.Failed)?.let { failed ->
            FailureBanner(
                message = stringResource(fileProblem(failed.problem), failed.ref.safeFileName),
                requestId = failed.requestId,
                actionLabel = if (canRetryFile(failed.problem)) stringResource(R.string.action_retry) else null,
                onAction = { state.sessionKey?.let { store.fileOpener.open(it, failed.ref, failed.toSave) } },
                onDismiss = store.fileOpener::close,
            )
        }
        state.runEnd?.let { RunEndNotice(it, onNewChat, conversation::dismissRunEnd) }
        state.failure?.let { failure -> ChatFailureBanner(state, failure, conversation, onBack, onNewChat) }
        ReturnedMessages(state, onUse = conversation::useReturned, onRemove = conversation::discardReturned)
        // Super Agent chosen by its own key is the same choice as naming nobody.
        val chosen = state.agentKey.takeIf { agent != ChatAgent.Super }
        if (state.canChooseAgent) AgentChoice(chosen, agentName, agents, conversation::chooseAgent, store::loadAgents)
        Composer(conversation, state, canAttach = supports.chatAttachments)
    }

    state.consentRequest?.let { request ->
        ConsentDialog(
            request = request,
            workspaceName = workspaceName,
            mentionsFiles = supports.chatAttachments,
            processor = store.tools.aiProcessor(),
            onAllow = conversation::allowConsent,
            onDecline = conversation::declineConsent,
        )
    }
    reportedAnswer?.let { answer -> ReportDialog(answer, onClose = { reportedAnswer = null }) }
}

@Composable
private fun Messages(
    state: ChatConversation.State,
    setup: ChatSetup.State,
    setupActions: SetupCardActions,
    agentName: String,
    suggestions: List<ChatSuggestion>,
    canOpenFiles: Boolean,
    opening: ChatFileOpener.State,
    actions: MessageActions,
    onSuggestion: (String) -> Unit,
    modifier: Modifier,
) {
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    // New words are followed only while the person is at the end; reading further up is not disturbed.
    var follow by remember { mutableStateOf(true) }
    LaunchedEffect(listState) {
        var start = 0 to 0
        snapshotFlow { listState.isScrollInProgress }.collect { scrolling ->
            val place = listState.firstVisibleItemIndex to listState.firstVisibleItemScrollOffset
            if (scrolling) {
                start = place
                return@collect
            }
            // Words that came in during a touch leave the end out of sight; only moving up stops the following.
            // The whole move counts, not its last step: a finger may roll back or go on past the first message.
            val movedUp = place.first < start.first || (place.first == start.first && place.second < start.second)
            follow = !listState.canScrollForward || (follow && !movedUp)
            if (follow && listState.canScrollForward) listState.scrollToItem(listState.layoutInfo.totalItemsCount - 1, END_OFFSET)
        }
    }
    val last = state.messages.lastOrNull()
    LaunchedEffect(state.messages.size) {
        // The person's own new message always comes into view.
        if (state.phase == ChatConversation.Phase.STREAMING) {
            follow = true
            // Also while the list still glides from a swipe, which this ends.
            if (state.messages.isNotEmpty()) listState.scrollToItem(state.messages.size - 1, END_OFFSET)
        }
    }
    // A banner, picked files or the keyboard make the list shorter: its end stays in view then too.
    val height by remember { derivedStateOf { listState.layoutInfo.viewportSize.height } }
    val extra = setup.cards.size + (if (setup.needsSignIn) 1 else 0) + (if (suggestions.isEmpty()) 0 else 1)
    LaunchedEffect(state.messages.size, last?.content?.length, last?.delivery, extra, follow, height) {
        val count = state.messages.size + extra
        // Never while the list moves under a finger or still glides from it: new words would undo the swipe.
        if (follow && !listState.isScrollInProgress && state.messages.isNotEmpty()) listState.scrollToItem(count - 1, END_OFFSET)
    }
    Column(modifier.fillMaxWidth()) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxWidth().weight(1f),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (state.messages.isEmpty()) {
                item(key = "empty") {
                    Text(
                        text = if (state.phase == ChatConversation.Phase.LOADING_HISTORY) {
                            stringResource(R.string.chat_loading_history)
                        } else {
                            stringResource(R.string.chat_empty_hint_agent, agentName)
                        },
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            items(state.messages, key = { it.id }) { message ->
                MessageBubble(message, agentName, state.activity, canOpenFiles, opening, actions)
            }
            items(setup.cards, key = { "setup-${it.id}" }) { card -> SetupCard(card, setup, state, setupActions) }
            if (setup.needsSignIn) item(key = "setup-sign-in") { SetupSignIn(setupActions.onSignIn) }
            if (suggestions.isNotEmpty()) item(key = "suggestions") { Suggestions(suggestions, onSuggestion) }
        }
        // Under the messages, never over their words.
        if (!follow && listState.canScrollForward) {
            TextButton(
                onClick = {
                    scope.launch {
                        listState.scrollToItem((listState.layoutInfo.totalItemsCount - 1).coerceAtLeast(0), END_OFFSET)
                        follow = true
                    }
                },
                modifier = Modifier.align(Alignment.CenterHorizontally),
            ) { Text(stringResource(R.string.chat_jump_to_latest)) }
        }
    }
}

/** Larger than any message is tall, so the list stops at its end. */
private const val END_OFFSET = 1_000_000

@Composable
private fun Suggestions(suggestions: List<ChatSuggestion>, onSuggestion: (String) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(chipRowSpacing())) {
        suggestions.forEach { suggestion ->
            val text = stringResource(suggestionText(suggestion))
            SuggestionChip(
                onClick = { onSuggestion(text) },
                label = { Text(text, modifier = Modifier.padding(vertical = 6.dp)) },
            )
        }
    }
}

/** What the reply is doing. A run this device does not follow is said plainly, never shown as idle. */
@Composable
private fun RunStatus(state: ChatConversation.State, agentName: String, canLeave: Boolean) {
    val text = when {
        state.phase == ChatConversation.Phase.STOPPING -> stringResource(R.string.chat_stopping)
        state.runsElsewhere -> listOfNotNull(
            stringResource(R.string.chat_runs_elsewhere, agentName),
            if (canLeave) stringResource(R.string.chat_runs_can_leave) else null,
        ).joinToString(" ")
        state.phase == ChatConversation.Phase.STREAMING -> stringResource(activityText(state.activity))
        else -> return
    }
    Text(
        text = text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
private fun ChatFailureBanner(
    state: ChatConversation.State,
    failure: ChatFailure,
    conversation: ChatConversation,
    onBack: () -> Unit,
    onNewChat: () -> Unit,
) {
    FailureBanner(
        message = stringResource(failureMessage(failure.kind)),
        requestId = failure.requestId,
        actionLabel = when {
            state.canRetry -> stringResource(retryLabel(failure.recovery))
            failure.kind == ChatFailure.Kind.CHECK_CHATS -> stringResource(R.string.chat_check_chats)
            failure.kind == ChatFailure.Kind.START_NEW_CHAT -> stringResource(R.string.chat_new)
            else -> null
        },
        onAction = when {
            state.canRetry -> conversation::retry
            failure.kind == ChatFailure.Kind.CHECK_CHATS -> onBack
            failure.kind == ChatFailure.Kind.START_NEW_CHAT -> onNewChat
            else -> null
        },
        onDismiss = conversation::dismissFailure,
    )
}

@StringRes
fun activityText(activity: ChatConversation.Activity): Int = when (activity) {
    ChatConversation.Activity.STARTING -> R.string.chat_working
    ChatConversation.Activity.THINKING -> R.string.chat_thinking
    ChatConversation.Activity.USING_TOOLS -> R.string.chat_using_tools
    ChatConversation.Activity.WRITING -> R.string.chat_replying
}

@StringRes
private fun suggestionText(suggestion: ChatSuggestion): Int = when (suggestion) {
    ChatSuggestion.PLAN_MY_DAY -> R.string.chat_suggest_plan_my_day
    ChatSuggestion.WHAT_NEEDS_ME -> R.string.chat_suggest_what_needs_me
    ChatSuggestion.DRAFT_A_REPLY -> R.string.chat_suggest_draft_a_reply
    ChatSuggestion.SET_UP_A_ROUTINE -> R.string.chat_suggest_set_up_a_routine
    ChatSuggestion.WHAT_CAN_YOU_DO -> R.string.chat_suggest_what_can_you_do
    ChatSuggestion.HELP_ME_START -> R.string.chat_suggest_help_me_start
    ChatSuggestion.WHAT_DO_YOU_NEED -> R.string.chat_suggest_what_do_you_need
    ChatSuggestion.EXPLAIN_THE_CODE -> R.string.chat_suggest_explain_the_code
    ChatSuggestion.SUMMARIZE_THE_FILE -> R.string.chat_suggest_summarize_the_file
    ChatSuggestion.MAKE_IT_SHORTER -> R.string.chat_suggest_make_it_shorter
    ChatSuggestion.TURN_INTO_STEPS -> R.string.chat_suggest_turn_into_steps
    ChatSuggestion.WHAT_NEXT -> R.string.chat_suggest_what_next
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
    ChatFailure.Kind.HISTORY_INCOMPLETE -> R.string.chat_failure_history_incomplete
    ChatFailure.Kind.CHECK_CHATS -> R.string.chat_failure_check_chats
    ChatFailure.Kind.RUN_IN_PROGRESS -> R.string.chat_failure_run_in_progress
    ChatFailure.Kind.FILES_USED -> R.string.chat_failure_files_used
    ChatFailure.Kind.AGENT_UNAVAILABLE -> R.string.chat_failure_agent_unavailable
    ChatFailure.Kind.HAND_OVER_UNFINISHED -> R.string.setup_hand_over_unfinished
    ChatFailure.Kind.HAND_OVER_BUSY -> R.string.setup_hand_over_busy
}

@StringRes
private fun retryLabel(recovery: ChatFailure.Recovery): Int = when (recovery) {
    is ChatFailure.Recovery.Resend -> R.string.chat_retry_send
    is ChatFailure.Recovery.Reconcile -> R.string.chat_retry_check
    ChatFailure.Recovery.StopAgain -> R.string.chat_retry_stop
    ChatFailure.Recovery.ReloadHistory -> R.string.chat_retry_reload
    ChatFailure.Recovery.ContinueHistory -> R.string.chat_retry_continue
    ChatFailure.Recovery.None -> R.string.action_retry
}
