package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Me
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.problemBody
import com.nextlevelbuilder.dewee.ui.roleLabel
import com.nextlevelbuilder.dewee.ui.statusLabel
import com.nextlevelbuilder.dewee.ui.work.SectionHeading
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore

/** Who is signed in, which workspace is open, and the way out. The root of the More tab. */
@Composable
fun MoreScreen(
    state: WorkspaceStore.State<*>,
    onSelectWorkspace: (String) -> Unit,
    onRetry: () -> Unit,
    onSignOut: () -> Unit,
) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Text(
            text = stringResource(R.string.tab_more),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp).semantics { heading() },
        )
        SectionHeading(R.string.more_account)
        Account(state.account, onRetry)
        HorizontalDivider()
        if (state.workspaces.isNotEmpty()) {
            SectionHeading(R.string.more_workspaces)
            Column(Modifier.selectableGroup()) {
                state.workspaces.forEach { WorkspaceRow(it, it.id == state.selected?.id, onSelectWorkspace) }
            }
            HorizontalDivider()
        }
        Column(Modifier.padding(16.dp)) {
            Text(
                text = stringResource(R.string.more_sign_out_body),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(bottom = 8.dp),
            )
            OutlinedButton(onClick = onSignOut) { Text(stringResource(R.string.more_sign_out)) }
        }
    }
}

@Composable
private fun Account(account: LoadState<Me>, onRetry: () -> Unit) {
    when (account) {
        is LoadState.Content -> {
            val user = account.value.user
            val name = user.displayName.orEmpty().ifBlank { user.email }
            ListItem(
                headlineContent = { Text(name) },
                supportingContent = user.email.takeIf { it.isNotBlank() && it != name }?.let { email -> { Text(email) } },
            )
        }
        is Problem -> FailureBanner(
            message = stringResource(problemBody(account)),
            requestId = account.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = onRetry,
        )
        LoadState.Loading, LoadState.Empty, LoadState.SignedOut ->
            ListItem(headlineContent = { Text(stringResource(R.string.more_account_loading)) })
    }
}

@Composable
private fun WorkspaceRow(workspace: Workspace, isSelected: Boolean, onSelect: (String) -> Unit) {
    ListItem(
        headlineContent = { Text(workspace.name) },
        supportingContent = {
            Text(
                stringResource(
                    R.string.workspace_role_and_status,
                    stringResource(roleLabel(workspace.memberRole)),
                    stringResource(statusLabel(workspace)),
                ),
            )
        },
        leadingContent = { RadioButton(selected = isSelected, onClick = null) },
        modifier = Modifier.selectable(selected = isSelected, role = Role.RadioButton) { onSelect(workspace.id) },
    )
}
