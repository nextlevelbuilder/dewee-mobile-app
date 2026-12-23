package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Device
import com.nextlevelbuilder.dewee.core.DeviceGrant
import com.nextlevelbuilder.dewee.core.DeviceGrantState
import com.nextlevelbuilder.dewee.core.DeviceKind
import com.nextlevelbuilder.dewee.core.DeviceState
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.DesktopTarget
import com.nextlevelbuilder.dewee.more.DevicesStore
import com.nextlevelbuilder.dewee.more.GrantAccess
import com.nextlevelbuilder.dewee.more.GrantAction
import com.nextlevelbuilder.dewee.more.Revoke
import com.nextlevelbuilder.dewee.more.RevokeTarget
import com.nextlevelbuilder.dewee.more.WriteResult
import com.nextlevelbuilder.dewee.more.canBeRevoked
import com.nextlevelbuilder.dewee.more.describedAccess
import com.nextlevelbuilder.dewee.more.isGoneAfterUnknown
import com.nextlevelbuilder.dewee.more.toWriteResult
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.DialogNote
import com.nextlevelbuilder.dewee.ui.LiveReadView
import com.nextlevelbuilder.dewee.ui.TechnicalDetails
import com.nextlevelbuilder.dewee.ui.relativeTime
import com.nextlevelbuilder.dewee.ui.rememberNow

/** The person's own enrolled devices, what agents may do on them, and ending either. */
@Composable
fun DevicesScreen(store: DevicesStore, onBack: () -> Unit) {
    val unknownDevice = stringResource(R.string.more_device_unknown)
    MoreDetail(stringResource(R.string.more_devices), onBack) {
        LiveReadView(store.access, stringResource(R.string.more_devices_empty_title), stringResource(R.string.more_devices_empty_body)) { access ->
            LazyColumn(Modifier.fillMaxSize()) {
                items(access.devices, key = { "device:${it.id}" }) { device ->
                    DeviceItem(store, device, access.grantsOn(device))
                    HorizontalDivider()
                }
                items(access.grantsElsewhere, key = { "grant:${it.id}" }) { grant ->
                    Column(Modifier.padding(16.dp)) { GrantItem(store, grant, unknownDevice) }
                    HorizontalDivider()
                }
                item(key = "note") { Note(stringResource(R.string.more_devices_note)) }
            }
        }
    }
    RevokeDialog(store)
}

@Composable
private fun DeviceItem(store: DevicesStore, device: Device, grants: List<DeviceGrant>) {
    val name = deviceName(device)
    val now by rememberNow()
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Subheading(name)
        val seen = wireInstantOrNull(device.lastSeenAt)?.let { stringResource(R.string.more_device_seen, relativeTime(it, now)) }
        val state = stringResource(deviceState(device.state))
        Supporting(stringResource(deviceKind(device.kind)))
        Supporting(if (seen == null || device.state == DeviceState.ONLINE) state else stringResource(R.string.more_connector_line, state, seen))
        if (store.canRevoke(device)) {
            val spoken = stringResource(R.string.more_device_remove_named, name)
            OutlinedButton(
                onClick = { store.ask(RevokeTarget.OfDevice(device)) },
                modifier = Modifier.semantics { contentDescription = spoken },
            ) { Text(stringResource(R.string.more_device_remove)) }
        }
        if (grants.isEmpty()) {
            Supporting(stringResource(R.string.more_grants_none))
        } else {
            grants.forEach { GrantItem(store, it, name) }
        }
        val details = listOfNotNull(device.platform, device.brokerVersion, device.id).filter { it.isNotBlank() }
        TechnicalDetails(details.joinToString("\n"))
    }
}

@Composable
private fun GrantItem(store: DevicesStore, grant: DeviceGrant, deviceName: String) {
    val agents = agentNames(grant)
    val now by rememberNow()
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(agents, style = MaterialTheme.typography.bodyLarge)
        Text(scopeText(grant.describedAccess), style = MaterialTheme.typography.bodyMedium)
        val expiry = wireInstantOrNull(grant.expiresAt)?.let { at ->
            stringResource(if (at.isAfter(now)) R.string.more_grant_expires else R.string.more_grant_ended, relativeTime(at, now))
        }
        val state = stringResource(grantState(grant.state))
        Supporting(if (expiry == null || grant.state == DeviceGrantState.REVOKED) state else stringResource(R.string.more_connector_line, state, expiry))
        if (grant.canBeRevoked) {
            val spoken = stringResource(R.string.more_grant_revoke_named, agents, deviceName)
            OutlinedButton(
                onClick = { store.ask(RevokeTarget.OfGrant(grant, deviceName)) },
                modifier = Modifier.semantics { contentDescription = spoken },
            ) { Text(stringResource(R.string.more_grant_revoke)) }
        }
    }
}

@Composable
private fun deviceName(device: Device): String = device.name.ifBlank { stringResource(deviceKind(device.kind)) }

@StringRes
private fun deviceKind(kind: DeviceKind): Int = when (kind) {
    DeviceKind.BROWSER -> R.string.more_device_browser
    DeviceKind.DESKTOP -> R.string.more_device_desktop
    DeviceKind.UNKNOWN -> R.string.more_device_unknown
}

@StringRes
private fun deviceState(state: DeviceState): Int = when (state) {
    DeviceState.ONLINE -> R.string.more_device_online
    DeviceState.OFFLINE -> R.string.more_device_offline
    DeviceState.REVOKED -> R.string.more_grant_state_revoked
    DeviceState.UNKNOWN -> R.string.more_state_unknown
}

@StringRes
private fun grantState(state: DeviceGrantState): Int = when (state) {
    DeviceGrantState.ACTIVE -> R.string.more_grant_state_active
    DeviceGrantState.EXPIRED -> R.string.more_grant_state_expired
    DeviceGrantState.REVOKED -> R.string.more_grant_state_revoked
    DeviceGrantState.UNKNOWN -> R.string.more_state_unknown
}

@Composable
private fun agentNames(grant: DeviceGrant): String {
    val former = stringResource(R.string.more_grant_former_agent)
    return grant.grantedAgents.map { it.name.ifBlank { former } }.distinct().joinToString(", ").ifEmpty { former }
}

@Composable
private fun scopeText(access: GrantAccess): String = when (access) {
    GrantAccess.Unknown -> stringResource(R.string.more_grant_unknown_scope)
    is GrantAccess.Browser -> {
        val what = stringResource(if (access.acts) R.string.more_grant_act_pages else R.string.more_grant_read_pages)
        val where = if (access.sites.isEmpty()) {
            stringResource(R.string.more_grant_no_site, what)
        } else {
            stringResource(R.string.more_grant_on_sites, what, access.sites.joinToString(", "))
        }
        if (access.tabOnly) stringResource(R.string.more_grant_detail, where, stringResource(R.string.more_grant_one_tab)) else where
    }
    is GrantAccess.Desktop -> desktopText(access)
}

@Composable
private fun desktopText(access: GrantAccess.Desktop): String {
    val scope = when (val target = access.target) {
        DesktopTarget.Folder -> stringResource(if (access.controls) R.string.more_grant_folder_change else R.string.more_grant_folder_read)
        else -> stringResource(
            R.string.more_grant_detail,
            stringResource(
                if (access.controls) R.string.more_grant_control else R.string.more_grant_watch,
                when (target) {
                    is DesktopTarget.App -> stringResource(R.string.more_grant_app, target.name)
                    DesktopTarget.WholeDesktop -> stringResource(R.string.more_grant_whole_desktop)
                    DesktopTarget.Other, DesktopTarget.Folder -> stringResource(R.string.more_grant_other_part)
                },
            ),
            stringResource(if (access.foreground) R.string.more_grant_foreground else R.string.more_grant_background),
        )
    }
    val names = access.actions.map { stringResource(actionName(it)) } +
        listOfNotNull(stringResource(R.string.more_grant_unnamed_actions, access.unnamedActions).takeIf { access.unnamedActions > 0 })
    return if (names.isEmpty()) scope else scope + "\n" + stringResource(R.string.more_grant_actions, names.joinToString(", "))
}

@StringRes
private fun actionName(action: GrantAction): Int = when (action) {
    GrantAction.SCREEN -> R.string.more_action_screen
    GrantAction.POINTER_MOVE -> R.string.more_action_pointer
    GrantAction.CLICK -> R.string.more_action_click
    GrantAction.SCROLL -> R.string.more_action_scroll
    GrantAction.DRAG -> R.string.more_action_drag
    GrantAction.TYPE -> R.string.more_action_type
    GrantAction.KEYS -> R.string.more_action_keys
    GrantAction.LIST_DISPLAYS -> R.string.more_action_displays
    GrantAction.LIST_APPS -> R.string.more_action_apps
    GrantAction.OPEN_APPS -> R.string.more_action_open_apps
    GrantAction.SWITCH_APPS -> R.string.more_action_switch_apps
    GrantAction.LIST_WINDOWS -> R.string.more_action_windows
    GrantAction.SWITCH_WINDOWS -> R.string.more_action_switch_windows
    GrantAction.WAIT -> R.string.more_action_wait
    GrantAction.READ_CLIPBOARD -> R.string.more_action_read_clipboard
    GrantAction.CHANGE_CLIPBOARD -> R.string.more_action_change_clipboard
    GrantAction.LIST_FILES -> R.string.more_action_list_files
    GrantAction.READ_FILES -> R.string.more_action_read_files
    GrantAction.CHANGE_FILES -> R.string.more_action_change_files
}

/** Asks, sends and explains one revoke. What it says always comes from the server's answer. */
@Composable
private fun RevokeDialog(store: DevicesStore) {
    val shown by store.revoke.collectAsStateWithLifecycle()
    val state by store.access.state.collectAsStateWithLifecycle()
    val isRefreshing by store.access.isRefreshing.collectAsStateWithLifecycle()
    val revoke = shown ?: return
    val isDevice = revoke.target is RevokeTarget.OfDevice
    val outcome = revoke.outcome
    if (outcome == null) {
        ConfirmDialog(
            title = stringResource(if (isDevice) R.string.more_remove_title else R.string.more_revoke_title),
            paragraphs = question(revoke),
            dismissLabel = stringResource(
                when {
                    revoke.isSending -> R.string.more_close
                    isDevice -> R.string.more_remove_keep
                    else -> R.string.more_revoke_keep
                },
            ),
            onDismiss = store::dismiss,
            confirmLabel = stringResource(
                when {
                    revoke.isSending -> if (isDevice) R.string.more_removing else R.string.more_revoking
                    isDevice -> R.string.more_remove_confirm
                    else -> R.string.more_revoke_confirm
                },
            ),
            canConfirm = !revoke.isSending,
            onConfirm = store::confirm,
        )
        return
    }
    val result = if (isGoneAfterUnknown(revoke, state, isRefreshing)) WriteResult.GONE else outcome.toWriteResult()
    val canRetry = result != WriteResult.GONE && store.canRetry(revoke, state, isRefreshing)
    ConfirmDialog(
        title = stringResource(resultTitle(result, isDevice)),
        paragraphs = emptyList(),
        dismissLabel = stringResource(R.string.more_close),
        onDismiss = store::dismiss,
        confirmLabel = if (canRetry) stringResource(R.string.action_retry) else null,
        note = DialogNote(stringResource(resultBody(result, isDevice)), revoke.requestId),
        onConfirm = store::confirm,
    )
}

@Composable
private fun question(revoke: Revoke): List<String> = when (val target = revoke.target) {
    is RevokeTarget.OfDevice -> listOf(
        stringResource(R.string.more_remove_body, deviceName(target.device)),
        stringResource(R.string.more_remove_note),
    )
    is RevokeTarget.OfGrant -> listOf(
        stringResource(R.string.more_revoke_body, agentNames(target.grant), target.deviceName, scopeText(target.grant.describedAccess)),
        stringResource(R.string.more_revoke_note),
    )
}

@StringRes
private fun resultTitle(result: WriteResult, isDevice: Boolean): Int = when (result) {
    WriteResult.DONE -> if (isDevice) R.string.more_removed_title else R.string.more_revoked_title
    WriteResult.UNCONFIRMED -> R.string.more_unconfirmed_title
    WriteResult.GONE -> R.string.more_gone_title
    WriteResult.SIGNED_OUT -> R.string.more_session_ended_title
    WriteResult.NOT_SENT, WriteResult.DENIED, WriteResult.REFUSED ->
        if (isDevice) R.string.more_not_removed_title else R.string.more_not_revoked_title
}

@StringRes
private fun resultBody(result: WriteResult, isDevice: Boolean): Int = when (result) {
    WriteResult.DONE -> if (isDevice) R.string.more_removed_body else R.string.more_revoked_body
    WriteResult.UNCONFIRMED -> if (isDevice) R.string.more_remove_unconfirmed else R.string.more_revoke_unconfirmed
    WriteResult.GONE -> if (isDevice) R.string.more_remove_gone else R.string.more_revoke_gone
    WriteResult.NOT_SENT -> R.string.more_not_sent
    WriteResult.SIGNED_OUT -> R.string.more_session_ended_body
    WriteResult.DENIED -> if (isDevice) R.string.more_remove_denied else R.string.more_revoke_denied
    WriteResult.REFUSED -> if (isDevice) R.string.more_remove_refused else R.string.more_revoke_refused
}
