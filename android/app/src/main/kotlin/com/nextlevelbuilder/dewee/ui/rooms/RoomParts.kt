package com.nextlevelbuilder.dewee.ui.rooms

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Room
import com.nextlevelbuilder.dewee.core.RoomDirectory
import com.nextlevelbuilder.dewee.core.RoomHistory
import com.nextlevelbuilder.dewee.core.RoomKind
import com.nextlevelbuilder.dewee.core.RoomRole
import com.nextlevelbuilder.dewee.rooms.RoomWrite
import com.nextlevelbuilder.dewee.ui.FailureBanner

/** A person by name; never by id. */
@Composable
internal fun personName(people: RoomDirectory, userId: String?): String =
    people.nameOf(userId) ?: stringResource(R.string.rooms_unknown_member)

/** A group by its name, a direct message by who it is with. */
@Composable
internal fun roomTitle(room: Room, people: RoomDirectory): String = when {
    room.kind == RoomKind.DM -> room.dmPeerUserId?.let { personName(people, it) } ?: stringResource(R.string.rooms_direct)
    else -> room.name.ifBlank { stringResource(R.string.rooms_group) }
}

@Composable
internal fun roleName(role: RoomRole): String = stringResource(
    when (role) {
        RoomRole.OWNER -> R.string.rooms_role_owner
        RoomRole.ADMIN -> R.string.rooms_role_admin
        RoomRole.MEMBER -> R.string.rooms_role_member
        RoomRole.VIEWER -> R.string.rooms_role_viewer
        RoomRole.SUGGEST -> R.string.rooms_role_suggest
        RoomRole.UNKNOWN -> R.string.role_unknown
    },
)

@Composable
internal fun historyName(history: RoomHistory): String = stringResource(
    when (history) {
        RoomHistory.NONE, RoomHistory.UNKNOWN -> R.string.rooms_history_none
        RoomHistory.LAST_20 -> R.string.rooms_history_20
        RoomHistory.LAST_100 -> R.string.rooms_history_100
        RoomHistory.LAST_500 -> R.string.rooms_history_500
        RoomHistory.ALL -> R.string.rooms_history_all
    },
)

@Composable
internal fun SectionTitle(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleMedium,
        modifier = Modifier.padding(top = 8.dp).semantics { heading() },
    )
}

@Composable
internal fun PickRow(text: String, checked: Boolean, enabled: Boolean = true, single: Boolean = false, onPick: () -> Unit) {
    val row = Modifier.fillMaxWidth().heightIn(min = 48.dp)
    Row(
        if (single) {
            row.selectable(checked, enabled = enabled, role = Role.RadioButton, onClick = onPick)
        } else {
            row.toggleable(checked, enabled = enabled, role = Role.Checkbox, onValueChange = { onPick() })
        },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (single) RadioButton(selected = checked, onClick = null, enabled = enabled)
        else Checkbox(checked = checked, onCheckedChange = null, enabled = enabled)
        Text(text, style = MaterialTheme.typography.bodyLarge)
    }
}

/** What became of a change that did not simply go through. */
@Composable
internal fun WriteProblem(write: RoomWrite?, onDismiss: () -> Unit) {
    val (message, requestId) = when (write) {
        null, RoomWrite.Done -> return
        is RoomWrite.Refused -> R.string.rooms_change_failed to write.requestId
        is RoomWrite.Stale -> R.string.rooms_change_stale to write.requestId
        is RoomWrite.Unknown -> R.string.rooms_change_unknown to write.requestId
    }
    FailureBanner(stringResource(message), requestId, actionLabel = null, onAction = null, onDismiss = onDismiss)
}
