package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.AiConsentStore
import com.nextlevelbuilder.dewee.core.Workspace
import com.nextlevelbuilder.dewee.more.WebLinks

/** What is sent to an AI model, and the person's own answer for each workspace, to give or take back. */
@Composable
fun PrivacyScreen(consent: AiConsentStore, workspaces: List<Workspace>, onBack: () -> Unit) {
    val answers by consent.answers.collectAsStateWithLifecycle()
    val processors by consent.processors.collectAsStateWithLifecycle()
    MoreDetail(stringResource(R.string.more_privacy), onBack) {
        ScrollingText {
            Subheading(stringResource(R.string.more_ai_title))
            Text(stringResource(R.string.more_ai_body))
            workspaces.forEach { workspace ->
                // Read through the answers, so a change made in a chat shows here at once.
                val isAllowed = remember(answers, processors, workspace.id) { consent.isAllowed(workspace.id) }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .toggleable(isAllowed, role = Role.Switch) { consent.setAllowed(workspace.id, it) }
                        .heightIn(min = 56.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(R.string.more_ai_allow, workspace.name),
                        style = MaterialTheme.typography.bodyLarge,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(16.dp))
                    Switch(checked = isAllowed, onCheckedChange = null)
                }
                processors[workspace.id]?.let { processor ->
                    Supporting(stringResource(R.string.chat_consent_processor, processor.name))
                    if (processor.fallbackNames.isNotEmpty()) {
                        Supporting(stringResource(R.string.chat_consent_processor_fallback, processor.fallbackNames.joinToString(", ")))
                    }
                    if (processor.otherProviders) Supporting(stringResource(R.string.chat_consent_processor_others))
                }
            }
            if (workspaces.isEmpty()) Supporting(stringResource(R.string.more_ai_no_workspace))
            Supporting(stringResource(R.string.more_ai_note))
            HorizontalDivider()
            Subheading(stringResource(R.string.more_device_data_title))
            Text(stringResource(R.string.more_device_data_body))
            WebLinkRow(stringResource(R.string.more_privacy_policy), WebLinks.PRIVACY)
        }
    }
}
