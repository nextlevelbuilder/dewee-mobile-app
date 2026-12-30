package com.nextlevelbuilder.dewee.ui.rooms

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomMessage
import com.nextlevelbuilder.dewee.core.RoomSender
import com.nextlevelbuilder.dewee.core.WorkIds
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.rooms.RoomConversation
import com.nextlevelbuilder.dewee.rooms.RoomFeed
import com.nextlevelbuilder.dewee.ui.MarkdownText
import com.nextlevelbuilder.dewee.ui.chat.rememberLinkOpener
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow
import java.time.Instant

/** The messages, newest at the bottom. Older pages are added above without moving the place. */
@Composable
internal fun RoomTimeline(
    state: RoomConversation.State,
    feed: RoomFeed,
    people: RoomDirectory,
    canReply: Boolean,
    conversation: RoomConversation,
    onOpen: (AppRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    val list = rememberLazyListState()
    var follows by rememberSaveable { mutableStateOf(true) }
    LaunchedEffect(list) {
        snapshotFlow { list.isScrollInProgress }.collect { scrolling ->
            if (!scrolling) follows = list.firstVisibleItemIndex == 0
        }
    }
    val newest = feed.messages.lastOrNull()?.id
    LaunchedEffect(newest) { if (follows) list.scrollToItem(0) }
    // Only what is on screen counts as read.
    LaunchedEffect(feed.latest, follows) { if (follows) conversation.markSeen() }

    val byId = remember(feed.messages) { feed.messages.associateBy { it.id } }
    val accepted = remember(feed.messages) { feed.messages.filter { it.isPrivate && it.phase == "accepted" }.mapNotNull { it.taskId }.toSet() }
    val newestFirst = remember(feed.messages) { feed.messages.asReversed() }
    val openLink = rememberLinkOpener()
    val now by rememberNow()

    Box(modifier.fillMaxWidth()) {
        LazyColumn(Modifier.fillMaxSize(), state = list, reverseLayout = true, contentPadding = PaddingValues(vertical = 8.dp)) {
            items(newestFirst, key = { it.id }) { message ->
                MessageRow(
                    message = message,
                    parent = message.replyToId?.let(byId::get),
                    feed = feed,
                    people = people,
                    now = now,
                    onReply = if (canReply && !message.isRemoved && !message.isPrivate && message.sender != RoomSender.SYSTEM) {
                        { conversation.replyTo(message.id) }
                    } else {
                        null
                    },
                    openLink = openLink,
                    result = { ResultActions(message, state, isAccepted = message.taskId in accepted, conversation, onOpen) },
                )
            }
            if (feed.older != null) {
                item(key = "older") {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        TextButton(onClick = conversation::loadOlder, enabled = !state.isLoadingOlder) {
                            Text(stringResource(R.string.rooms_earlier))
                        }
                    }
                }
            }
            if (feed.messages.isEmpty()) {
                item(key = "empty") {
                    Text(stringResource(R.string.rooms_start), Modifier.padding(16.dp), style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
        if (!follows) {
            Button(
                onClick = { follows = true },
                modifier = Modifier.align(Alignment.BottomCenter).padding(8.dp),
            ) { Text(stringResource(R.string.rooms_latest)) }
        }
    }
    LaunchedEffect(follows) { if (follows && list.firstVisibleItemIndex != 0) list.scrollToItem(0) }
}

/** Who wrote a message, by name. */
@Composable
internal fun senderName(message: RoomMessage, feed: RoomFeed, people: RoomDirectory): String = when (message.sender) {
    RoomSender.SYSTEM -> stringResource(R.string.rooms_system)
    RoomSender.AGENT -> feed.agents.firstOrNull { it.key == message.senderAgentKey }?.name ?: stringResource(R.string.rooms_agent)
    RoomSender.HUMAN ->
        if (message.senderUserId == people.selfUserId) stringResource(R.string.rooms_you) else personName(people, message.senderUserId)
}

private fun phaseLabel(phase: String): Int = when (phase) {
    "running" -> R.string.rooms_running
    "completed" -> R.string.rooms_completed
    "failed" -> R.string.rooms_failed_run
    "cancelled" -> R.string.rooms_cancelled
    "needs_approval" -> R.string.rooms_needs_approval
    "accepted" -> R.string.rooms_you_accepted
    else -> R.string.rooms_outcome_unconfirmed
}

@Composable
private fun MessageRow(
    message: RoomMessage,
    parent: RoomMessage?,
    feed: RoomFeed,
    people: RoomDirectory,
    now: Instant,
    onReply: (() -> Unit)?,
    openLink: (String, String) -> Unit,
    result: @Composable () -> Unit,
) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
        val name = senderName(message, feed, people)
        FlowRow(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(name, style = MaterialTheme.typography.titleSmall)
            if (message.sender == RoomSender.AGENT && name != stringResource(R.string.rooms_agent)) {
                Text(stringResource(R.string.rooms_agent), style = MaterialTheme.typography.labelMedium)
            }
            if (message.isPrivate) {
                Text(stringResource(R.string.rooms_private), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.tertiary)
                message.phase?.takeIf { it != "accepted" }?.let { Text(stringResource(phaseLabel(it)), style = MaterialTheme.typography.labelMedium) }
            }
            wireInstantOrNull(message.createdAt)?.let {
                Text(relativeTime(it, now), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (message.isRemoved) {
            Text(stringResource(R.string.rooms_removed), color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            if (message.replyToId != null) {
                val quoted = when {
                    parent == null -> stringResource(R.string.rooms_reply_earlier)
                    parent.isRemoved -> stringResource(R.string.rooms_removed)
                    else -> stringResource(R.string.rooms_replying_to, senderName(parent, feed, people)) + " · " + parent.body
                }
                Text(
                    quoted,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            // What an agent says to the whole room about its work is its state, never the result.
            val status = when {
                message.phase == "accepted" -> R.string.rooms_you_accepted
                message.phase != null && !message.isPrivate && message.sender == RoomSender.AGENT ->
                    if (message.phase == "completed") R.string.rooms_delivered else phaseLabel(message.phase!!)
                else -> null
            }
            if (status != null) {
                Text(stringResource(status), style = MaterialTheme.typography.bodyLarge)
            } else {
                val blocks = remember(message.body) { MarkdownBlock.split(message.body) }
                var revealed by rememberSaveable { mutableStateOf(false) }
                MarkdownText(blocks, openLink, revealed = revealed, onReveal = { revealed = true })
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (onReply != null) TextButton(onClick = onReply) { Text(stringResource(R.string.rooms_reply)) }
                result()
            }
        }
    }
    HorizontalDivider()
}

/** What the requester can do with an agent's private answer. */
@Composable
private fun ResultActions(
    message: RoomMessage,
    state: RoomConversation.State,
    isAccepted: Boolean,
    conversation: RoomConversation,
    onOpen: (AppRoute) -> Unit,
) {
    if (!message.isPrivate || message.sender != RoomSender.AGENT) return
    val task = message.taskId?.takeIf(WorkIds::isUuid)
    if (task != null && message.phase == "completed" && !isAccepted) {
        TextButton(onClick = { conversation.accept(task) }, enabled = task !in state.accepting) {
            Text(stringResource(R.string.rooms_accept))
        }
        if (task in state.acceptFailed) Text(stringResource(R.string.rooms_accept_failed), color = MaterialTheme.colorScheme.error)
    }
    message.approvalId?.let(AppRoute::Case)?.takeIf { it.isValid }?.let { route ->
        TextButton(onClick = { onOpen(route) }) { Text(stringResource(R.string.rooms_review)) }
    }
    if (task != null) TextButton(onClick = { onOpen(AppRoute.Task(task)) }) { Text(stringResource(R.string.rooms_open_task)) }
}
