package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.Workspace

/** The heading of a tab's own list, with the workspace it belongs to and the way to change it. */
@Composable
fun TabHeader(
    tab: ShellTab,
    selected: Workspace?,
    workspaces: List<Workspace>,
    onSelect: (String) -> Unit,
    below: @Composable () -> Unit = {},
) {
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)) {
        Text(
            text = stringResource(tab.label),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics { heading() },
        )
        if (selected != null) WorkspaceSwitcher(selected, workspaces, onSelect)
        below()
    }
}

@Composable
private fun WorkspaceSwitcher(selected: Workspace, workspaces: List<Workspace>, onSelect: (String) -> Unit) {
    if (workspaces.size < 2) {
        Text(
            text = stringResource(R.string.workspace_name, selected.name),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(vertical = 8.dp),
        )
        return
    }
    var expanded by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { expanded = true }, modifier = Modifier.outdented()) {
            Text(stringResource(R.string.workspace_switch, selected.name))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }, border = menuBorder()) {
            workspaces.forEach { workspace ->
                DropdownMenuItem(
                    text = {
                        Column(Modifier.padding(vertical = 6.dp)) {
                            Text(if (workspace.id == selected.id) stringResource(R.string.workspace_current, workspace.name) else workspace.name)
                            Text(
                                text = stringResource(statusLabel(workspace)),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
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
