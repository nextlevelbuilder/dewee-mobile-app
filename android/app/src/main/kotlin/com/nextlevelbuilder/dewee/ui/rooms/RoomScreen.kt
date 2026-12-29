package com.nextlevelbuilder.dewee.ui.rooms

import android.app.Activity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatConversation
import com.nextlevelbuilder.dewee.core.AiProcessor
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.core.RoomVisibility
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.rooms.RoomDraft
import com.nextlevelbuilder.dewee.rooms.RoomsStore
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LoadingView
import com.nextlevelbuilder.dewee.ui.StatusMessage
import com.nextlevelbuilder.dewee.ui.chat.ConsentDialog
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.workspace.LoadState

/** One room or direct message. It asks for what is new only while it is on screen. */
@Composable
fun RoomScreen(
    store: RoomsStore,
    roomId: String,
    workspaceName: String,
    processor: AiProcessor?,
    hasAgents: Boolean,
    onOpen: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val conversation = remember(store, roomId) { store.conversation(roomId) }
    val activity: Activity? = LocalActivity.current
    DisposableEffect(conversation) {
        // Leaving the room forgets what was read; turning the device does not.
        onDispose { if (activity?.isChangingConfigurations != true) store.release(conversation) }
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(conversation, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            store.directory.refresh()
            conversation.follow()
        }
    }
    val state by conversation.state.collectAsStateWithLifecycle()
    val directory by store.directory.state.collectAsStateWithLifecycle()
    val writing by store.writing.collectAsStateWithLifecycle()
    val partial by store.partlyInvited.collectAsStateWithLifecycle()
    var asksConsent by remember { mutableStateOf(false) }

    val feed = state.feed
    val people = (directory as? LoadState.Content)?.value
    if (feed == null || people == null) {
        val problem = state.problem ?: directory as? LoadState.Offline ?: directory as? LoadState.Failed
        Column(Modifier.fillMaxSize()) {
            DetailHeader("", onBack)
            if (problem == null) {
                LoadingView()
            } else {
                StatusMessage(
                    title = stringResource(R.string.rooms_open_failed),
                    body = stringResource(problemBody(problem)),
                    requestId = problem.requestId,
                    actionLabel = stringResource(R.string.action_retry),
                    onAction = {
                        store.directory.refresh()
                        conversation.reload()
                    },
                )
            }
        }
        return
    }

    val room = feed.room
    val draft = writing[roomId] ?: RoomDraft()
    val title = roomTitle(room, people)
    // Words for agents go to an AI model, so the person agrees to that first, as in a chat.
    fun send() {
        val reachesAgents = feed.agents.isNotEmpty() &&
            (draft.uncertain?.let { it.visibility != RoomVisibility.PRIVATE } ?: !draft.isPrivate)
        if (reachesAgents && !store.isAiAllowed) asksConsent = true else conversation.send(people.selfUserId)
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        DetailHeader(title, onBack)
        if (room.kind == RoomKind.ROOM) {
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                val persons = pluralStringResource(R.plurals.rooms_people_count, feed.members.size, feed.members.size)
                val agents = pluralStringResource(R.plurals.rooms_agent_count, feed.agents.size, feed.agents.size)
                Text("$persons · $agents", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(end = 8.dp))
                TextButton(onClick = { onOpen(AppRoute.RoomMembers(roomId)) }) { Text(stringResource(R.string.rooms_members)) }
            }
        }
        if (roomId in partial) {
            FailureBanner(
                stringResource(R.string.rooms_partial),
                requestId = null,
                actionLabel = null,
                onAction = null,
                onDismiss = { store.dismissPartial(roomId) },
            )
        }
        state.problem?.let { problem ->
            FailureBanner(
                stringResource(R.string.rooms_stale, stringResource(problemBody(problem))),
                requestId = problem.requestId,
                actionLabel = stringResource(R.string.action_retry),
                onAction = conversation::refresh,
            )
        }
        RoomTimeline(
            state = state,
            feed = feed,
            people = people,
            canReply = room.canSend && !draft.isLocked,
            conversation = conversation,
            onOpen = onOpen,
            modifier = Modifier.weight(1f),
        )
        if (room.canSend) {
            RoomComposer(conversation, feed, people, draft, hasAgents, onSend = ::send)
        } else {
            Text(stringResource(R.string.rooms_read_only), Modifier.padding(16.dp), style = MaterialTheme.typography.bodyMedium)
        }
    }

    if (asksConsent) {
        ConsentDialog(
            request = ChatConversation.ConsentRequest.MESSAGE,
            processor = processor,
            workspaceName = workspaceName,
            mentionsFiles = false,
            onAllow = {
                asksConsent = false
                store.allowAi()
                conversation.send(people.selfUserId)
            },
            onDecline = { asksConsent = false },
        )
    }
}
