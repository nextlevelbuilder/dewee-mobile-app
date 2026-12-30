package com.nextlevelbuilder.dewee.ui.rooms

import com.nextlevelbuilder.dewee.ui.SignInAgainDialog
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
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
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.rooms.RoomsStore
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.openRowColors
import com.nextlevelbuilder.dewee.ui.opens
import com.nextlevelbuilder.dewee.ui.titleLines
import kotlinx.coroutines.delay

/** The person's group rooms and direct messages. */
@Composable
fun RoomsScreen(store: RoomsStore, onOpen: (AppRoute) -> Unit, onBack: (() -> Unit)?) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    // Unread counts move while the list is on screen, and only then.
    LaunchedEffect(store, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            store.index.refresh()
            while (true) {
                delay(LIST_POLL_MILLIS)
                store.index.refresh()
            }
        }
    }
    Column(Modifier.fillMaxSize()) {
        // As the Chats tab itself there is nothing to go back to.
        onBack?.let { DetailHeader(stringResource(R.string.rooms_title), it) }
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Button(onClick = { onOpen(AppRoute.NewRoom(isDirect = false)) }) { Text(stringResource(R.string.rooms_new_group)) }
            OutlinedButton(onClick = { onOpen(AppRoute.NewRoom(isDirect = true)) }) { Text(stringResource(R.string.rooms_new_direct)) }
        }
        HorizontalDivider()
        LiveReadView(store.index, stringResource(R.string.rooms_empty_title), stringResource(R.string.rooms_empty_body)) { index ->
            LazyColumn(Modifier.fillMaxSize()) {
                if (index.rooms.isEmpty()) {
                    item {
                        ListItem(
                            headlineContent = { Text(stringResource(R.string.rooms_empty_title)) },
                            supportingContent = { Text(stringResource(R.string.rooms_empty_body)) },
                        )
                    }
                }
                items(index.rooms, key = { it.id }) { RoomRow(it, index.people, onOpen) }
                if (index.isTruncated) item { Text(stringResource(R.string.rooms_truncated), Modifier.padding(16.dp)) }
            }
        }
    }
}

/** The sign-in was made before the server offered rooms to this phone. */
@Composable
fun RoomsNeedSignIn(onSignIn: () -> Unit) {
    var asks by rememberSaveable { mutableStateOf(false) }
    if (asks) SignInAgainDialog({ asks = false }, onSignIn)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)) {
        Text(stringResource(R.string.rooms_needs_sign_in), style = MaterialTheme.typography.bodyMedium)
        TextButton(onClick = { asks = true }) { Text(stringResource(R.string.signin_button)) }
    }
}

@Composable
private fun RoomRow(room: Room, people: RoomDirectory, onOpen: (AppRoute) -> Unit) {
    val route = AppRoute.Room(room.id)
    val details = listOfNotNull(
        stringResource(if (room.kind == RoomKind.DM) R.string.rooms_direct else R.string.rooms_group),
        if (room.isActive) null else stringResource(R.string.rooms_archived),
        room.unread.takeIf { it > 0 }?.let {
            val count = it.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            pluralStringResource(R.plurals.rooms_unread, count, count)
        },
    ).joinToString(" · ")
    ListItem(
        headlineContent = { Text(roomTitle(room, people), maxLines = titleLines(), overflow = TextOverflow.Ellipsis) },
        supportingContent = { Text(details) },
        colors = openRowColors(route),
        modifier = Modifier.opens(route, stringResource(R.string.rooms_open), onOpen),
    )
    HorizontalDivider()
}

private const val LIST_POLL_MILLIS = 15_000L
