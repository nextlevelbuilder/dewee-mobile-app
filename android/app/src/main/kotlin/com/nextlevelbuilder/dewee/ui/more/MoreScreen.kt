package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.auth.CustomTabsBrowserLauncher
import com.nextlevelbuilder.dewee.core.Me
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.more.MoreEntry
import com.nextlevelbuilder.dewee.more.moreEntries
import com.nextlevelbuilder.dewee.navigation.AccountRoute
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.ui.automation.AutomationEntry
import com.nextlevelbuilder.dewee.navigation.MoreRoute
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.isOpenRow
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.ui.roleLabel
import com.nextlevelbuilder.dewee.ui.statusLabel
import com.nextlevelbuilder.dewee.ui.work.SectionHeading
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore

/**
 * Who is signed in, which workspace is open, what else it holds, and everything about the account
 * and the app. The root of the More tab; it works whatever state the workspace is in.
 */
@Composable
fun MoreScreen(graph: AppGraph, state: WorkspaceStore.State<WorkspaceFeatures>) {
    val notice by graph.signInNotice.collectAsStateWithLifecycle()
    val open = state.access as? WorkspaceStore.Access.Ready<WorkspaceFeatures>
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Text(
            text = stringResource(R.string.tab_more),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp).semantics { heading() },
        )
        notice?.let { FailureBanner(stringResource(it), requestId = null, actionLabel = null, onAction = null) }
        if (open != null) {
            Column(Modifier.padding(horizontal = 16.dp)) { AutomationEntry(open) { graph.navigator.open(AppRoute.Automations) } }
        }
        SectionHeading(R.string.more_account)
        Account(state.account, graph.workspaces::refresh)
        HorizontalDivider()
        if (state.workspaces.isNotEmpty()) {
            SectionHeading(R.string.more_workspaces)
            Column(Modifier.selectableGroup()) {
                state.workspaces.forEach { WorkspaceRow(it, it.id == state.selected?.id, graph.workspaces::select) }
            }
            HorizontalDivider()
        }
        if (open != null) OpenWorkspaceEntries(graph, open.session)
        SectionHeading(R.string.more_settings)
        SettingsRow(graph, AccountRoute.Privacy, R.string.more_privacy, R.string.more_privacy_body)
        SettingsRow(graph, AccountRoute.Support, R.string.more_support, R.string.more_support_body)
        SettingsRow(graph, AccountRoute.About, R.string.more_about)
        SettingsRow(graph, AccountRoute.AccountDeletion, R.string.more_delete_account, R.string.more_delete_account_body)
        HorizontalDivider()
        SignOut(graph)
    }
}

@Composable
private fun SettingsRow(graph: AppGraph, route: AccountRoute, @StringRes title: Int, @StringRes body: Int? = null) {
    MoreRow(stringResource(title), body?.let { stringResource(it) }, isOpen = isOpenRow(route)) { graph.navigator.open(route) }
}

/** What the server offers this member in the open workspace; an entry it does not offer is not shown. */
@Composable
private fun OpenWorkspaceEntries(graph: AppGraph, session: WorkspaceSession) {
    val access by session.access.collectAsStateWithLifecycle()
    val entries = moreEntries(access.capabilities)
    if (entries.isEmpty()) return
    var asksToSignIn by rememberSaveable { mutableStateOf(false) }
    SectionHeading(R.string.more_in_workspace)
    entries.forEach { entry ->
        val body = stringResource(if (entry.needsSignIn) R.string.more_needs_sign_in else entry.body)
        MoreRow(stringResource(entry.title), body, isOpen = isOpenRow(entry.route)) {
            if (entry.needsSignIn) asksToSignIn = true else graph.navigator.open(entry.route)
        }
    }
    HorizontalDivider()
    if (asksToSignIn) {
        val context = LocalContext.current
        ConfirmDialog(
            title = stringResource(R.string.more_sign_in_again_title),
            paragraphs = listOf(stringResource(R.string.more_sign_in_again_body), stringResource(R.string.more_sign_in_again_drafts)),
            dismissLabel = stringResource(R.string.more_not_now),
            onDismiss = { asksToSignIn = false },
            confirmLabel = stringResource(R.string.signin_button),
            isDestructive = false,
            onConfirm = {
                asksToSignIn = false
                graph.startSignIn(CustomTabsBrowserLauncher(context), access.supports)
            },
        )
    }
}

@get:StringRes
private val MoreEntry.title: Int
    get() = when (route) {
        MoreRoute.Search -> R.string.more_search
        MoreRoute.Agents -> R.string.more_agents
        MoreRoute.Knowledge, MoreRoute.NewDocument, is MoreRoute.Document, MoreRoute.Entities -> R.string.more_knowledge
        MoreRoute.Usage -> R.string.more_usage
        MoreRoute.Connectors, is MoreRoute.Connector, MoreRoute.Skills -> R.string.more_connectors
        MoreRoute.Sources, is MoreRoute.Source -> R.string.sources_title
        MoreRoute.Activity, is MoreRoute.Trace -> R.string.activity_title
        MoreRoute.Devices -> R.string.more_devices
        MoreRoute.DevBoxes, is MoreRoute.DevBox -> R.string.devbox_title
        MoreRoute.Features -> R.string.more_features
    }

@get:StringRes
private val MoreEntry.body: Int
    get() = when (route) {
        MoreRoute.Search -> R.string.more_search_body
        MoreRoute.Agents -> R.string.more_agents_body
        MoreRoute.Knowledge, MoreRoute.NewDocument, is MoreRoute.Document, MoreRoute.Entities -> R.string.more_knowledge_body
        MoreRoute.Usage -> R.string.more_usage_body
        MoreRoute.Connectors, is MoreRoute.Connector, MoreRoute.Skills -> R.string.more_connectors_body
        MoreRoute.Sources, is MoreRoute.Source -> R.string.sources_title_body
        MoreRoute.Activity, is MoreRoute.Trace -> R.string.activity_title_body
        MoreRoute.Devices -> R.string.more_devices_body
        MoreRoute.DevBoxes, is MoreRoute.DevBox -> R.string.devbox_more_body
        MoreRoute.Features -> R.string.more_features_body
    }

@Composable
private fun SignOut(graph: AppGraph) {
    var asks by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.padding(16.dp)) {
        OutlinedButton(onClick = { asks = true }) { Text(stringResource(R.string.more_sign_out)) }
    }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.more_sign_out_title, graph.serverHost),
            paragraphs = listOf(stringResource(R.string.more_sign_out_body)),
            dismissLabel = stringResource(R.string.more_stay_signed_in),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.more_sign_out),
            onConfirm = {
                asks = false
                graph.signOut()
            },
        )
    }
}

@Composable
private fun Account(account: LoadState<Me>, onRetry: () -> Unit) {
    when (account) {
        is LoadState.Content -> {
            val user = account.value.user
            val name = user.displayName.orEmpty().ifBlank { user.email }
            MoreRow(name, user.email.takeIf { it != name })
        }
        is Problem -> FailureBanner(
            message = stringResource(problemBody(account)),
            requestId = account.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = onRetry,
        )
        LoadState.Loading, LoadState.Empty, LoadState.SignedOut -> MoreRow(stringResource(R.string.more_account_loading))
    }
}

@Composable
private fun WorkspaceRow(workspace: Workspace, isSelected: Boolean, onSelect: (String) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .selectable(selected = isSelected, role = Role.RadioButton) { onSelect(workspace.id) }
            .heightIn(min = 56.dp)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected = isSelected, onClick = null)
        Column(Modifier.padding(start = 16.dp)) {
            Text(workspace.name, style = MaterialTheme.typography.bodyLarge)
            Supporting(
                stringResource(
                    R.string.workspace_role_and_status,
                    stringResource(roleLabel(workspace.memberRole)),
                    stringResource(statusLabel(workspace)),
                ),
            )
        }
    }
}
