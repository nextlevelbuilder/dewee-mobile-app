package com.nextlevelbuilder.dewee.ui.rooms

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.rooms.RoomConversation
import com.nextlevelbuilder.dewee.rooms.RoomDraft
import com.nextlevelbuilder.dewee.rooms.RoomFeed
import com.nextlevelbuilder.dewee.ui.copyText
import com.nextlevelbuilder.dewee.ui.menuBorder

@Composable
internal fun RoomComposer(
    conversation: RoomConversation,
    feed: RoomFeed,
    people: RoomDirectory,
    draft: RoomDraft,
    hasAgents: Boolean,
    onSend: () -> Unit,
) {
    var choosesReaders by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        SendState(conversation, draft)
        feed.messages.firstOrNull { it.id == draft.replyToId }?.let { reply ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    stringResource(R.string.rooms_replying_to, senderName(reply, feed, people)) + " · " + reply.body,
                    style = MaterialTheme.typography.bodySmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
                )
                TextButton(onClick = { conversation.replyTo(null) }, enabled = !draft.isLocked) {
                    Text(stringResource(R.string.rooms_cancel_reply))
                }
            }
        }
        if (feed.room.kind == RoomKind.ROOM) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val chosen = draft.recipients.mapNotNull(people::nameOf)
                TextButton(onClick = { choosesReaders = true }, enabled = !draft.isLocked) {
                    Text(
                        when {
                            !draft.isPrivate -> stringResource(R.string.rooms_to_everyone)
                            chosen.isEmpty() -> stringResource(R.string.rooms_to_some)
                            else -> stringResource(R.string.rooms_private) + ": " + chosen.joinToString(", ")
                        },
                    )
                }
                if (hasAgents && !draft.isPrivate && feed.agents.isNotEmpty()) AskAgent(conversation, feed, draft)
            }
        }
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            OutlinedTextField(
                value = draft.uncertain?.body ?: draft.text,
                onValueChange = conversation::write,
                readOnly = draft.isLocked,
                label = { Text(stringResource(R.string.rooms_message)) },
                supportingText = if (draft.isPrivate) ({ Text(stringResource(R.string.rooms_private_hint)) }) else null,
                maxLines = 6,
                modifier = Modifier.weight(1f),
            )
            val label = stringResource(
                when {
                    draft.isSending -> R.string.rooms_sending
                    draft.uncertain != null -> R.string.rooms_retry_send
                    else -> R.string.rooms_send
                },
            )
            FilledIconButton(
                onClick = onSend,
                enabled = conversation.canSend(draft, people.selfUserId),
                modifier = Modifier.padding(bottom = 4.dp).size(48.dp),
            ) { Icon(painterResource(R.drawable.ic_send), contentDescription = label) }
        }
    }
    if (choosesReaders) Readers(conversation, feed, people, draft, onClose = { choosesReaders = false })
}

@Composable
private fun AskAgent(conversation: RoomConversation, feed: RoomFeed, draft: RoomDraft) {
    var open by remember { mutableStateOf(false) }
    Box {
        feed.agents.singleOrNull()?.let { agent ->
            TextButton(onClick = { conversation.write(mention(draft.text, agent.key)) }, enabled = !draft.isLocked) {
                Text(stringResource(R.string.rooms_ask_agent, agent.name))
            }
        } ?: TextButton(onClick = { open = true }, enabled = !draft.isLocked) { Text(stringResource(R.string.rooms_agents)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, border = menuBorder()) {
            feed.agents.forEach { agent ->
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.rooms_ask_agent, agent.name)) },
                    onClick = {
                        open = false
                        conversation.write(mention(draft.text, agent.key))
                    },
                )
            }
        }
    }
}

/** Agents are addressed by `@agent-key` in the words themselves. */
internal fun mention(text: String, agentKey: String): String {
    val before = text.trimEnd()
    return if (before.isEmpty()) "@$agentKey " else "$before @$agentKey "
}

@Composable
private fun Readers(conversation: RoomConversation, feed: RoomFeed, people: RoomDirectory, draft: RoomDraft, onClose: () -> Unit) {
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.rooms_who_reads)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                PickRow(stringResource(R.string.rooms_to_everyone), !draft.isPrivate, single = true) { conversation.setPrivate(false) }
                PickRow(stringResource(R.string.rooms_to_some), draft.isPrivate, single = true) {
                    if (!draft.isPrivate) conversation.setPrivate(true)
                }
                if (draft.isPrivate) {
                    feed.members.filter { it.userId != people.selfUserId }.forEach { member ->
                        PickRow(personName(people, member.userId), member.userId in draft.recipients) {
                            conversation.toggleRecipient(member.userId)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.rooms_done)) } },
    )
}

/** What happened to a send that did not simply arrive. */
@Composable
private fun SendState(conversation: RoomConversation, draft: RoomDraft) {
    val context = LocalContext.current
    val message = when {
        draft.isSending -> R.string.rooms_sending
        draft.isConflict -> R.string.rooms_send_conflict
        draft.uncertain != null -> R.string.rooms_send_unknown
        draft.failure?.isRateLimit == true -> R.string.rooms_send_wait
        draft.failure != null -> R.string.rooms_send_failed
        else -> return
    }
    Text(
        stringResource(message),
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.padding(horizontal = 8.dp).semantics { liveRegion = LiveRegionMode.Polite },
    )
    FlowRow {
        draft.failure?.requestId?.let { requestId ->
            val label = stringResource(R.string.chat_copy_request_id)
            TextButton(onClick = { copyText(context, label, requestId) }) { Text(label) }
        }
        val pending = draft.uncertain
        if (pending != null && !draft.isSending) {
            val label = stringResource(R.string.rooms_copy_message)
            TextButton(onClick = { copyText(context, label, pending.body) }) { Text(label) }
            TextButton(onClick = conversation::discard) { Text(stringResource(R.string.rooms_discard)) }
        }
    }
}
