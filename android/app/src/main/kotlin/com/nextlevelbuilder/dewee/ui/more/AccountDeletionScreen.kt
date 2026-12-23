package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.AccountDeletionOverview
import com.nextlevelbuilder.dewee.core.AccountDeletionRequest
import com.nextlevelbuilder.dewee.core.AccountDeletionStatus
import com.nextlevelbuilder.dewee.core.AccountDeletionWorkspace
import com.nextlevelbuilder.dewee.core.StepUpMethod
import com.nextlevelbuilder.dewee.core.WorkspaceDeletionOutcome
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.AccountDeletionStore
import com.nextlevelbuilder.dewee.more.DeletionNotice
import com.nextlevelbuilder.dewee.more.DeletionProof
import com.nextlevelbuilder.dewee.more.WebLinks
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.SecureScreen
import com.nextlevelbuilder.dewee.ui.appLocale

/**
 * What deleting the account does, what stands in its way, the proof it needs, and the way back
 * during the waiting period. Everything shown is the server's own answer.
 */
@Composable
fun AccountDeletionScreen(store: AccountDeletionStore, onBack: () -> Unit) {
    // A code or password is typed here.
    SecureScreen()
    val state by store.state.collectAsStateWithLifecycle()
    // Also when the person comes back from their mail or from the web, where it may have changed.
    LifecycleResumeEffect(store) {
        if (store.state.value.working == null) store.refresh()
        onPauseOrDispose { }
    }
    MoreDetail(stringResource(R.string.more_delete_account), onBack) {
        if (state.isReading || state.working != null) LinearProgressIndicator(Modifier.fillMaxWidth())
        state.notice?.let { Notice(it, store) }
        LoadStateView(state.overview, emptyTitle = "", emptyBody = "", onRetry = store::refresh) { overview ->
            ScrollingText {
                val pending = overview.pending
                if (pending != null) Pending(pending, state, store) else Consequences(overview, state, store)
                HorizontalDivider()
                Supporting(stringResource(R.string.more_deletion_web))
                WebLinkRow(stringResource(R.string.more_deletion_web_link), WebLinks.DELETE_ACCOUNT)
            }
        }
    }
}

@Composable
private fun Notice(notice: DeletionNotice, store: AccountDeletionStore) {
    val locale = appLocale()
    val text = when (notice) {
        is DeletionNotice.CodeSent -> {
            val until = wireInstantOrNull(notice.expiresAt)?.let { formatMoment(it, locale) }
            if (until == null) stringResource(R.string.more_deletion_code_sent) else stringResource(R.string.more_deletion_code_sent_until, until)
        }
        DeletionNotice.Cancelled -> stringResource(R.string.more_deletion_cancelled)
        is DeletionNotice.ProofRefused -> stringResource(R.string.more_deletion_proof_refused)
        is DeletionNotice.TooMany -> stringResource(R.string.more_deletion_too_many)
        is DeletionNotice.NotSent -> stringResource(R.string.more_deletion_not_sent)
        is DeletionNotice.Changed -> stringResource(R.string.more_deletion_changed)
        is DeletionNotice.CodeNotSent -> stringResource(R.string.more_deletion_code_not_sent)
        is DeletionNotice.Unconfirmed -> stringResource(R.string.more_deletion_unconfirmed)
    }
    if (notice is DeletionNotice.CodeSent || notice == DeletionNotice.Cancelled) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier.padding(16.dp).semantics { liveRegion = LiveRegionMode.Polite },
        )
    } else {
        FailureBanner(text, notice.requestId, actionLabel = null, onAction = null, onDismiss = store::dismissNotice)
    }
}

@Composable
private fun Pending(request: AccountDeletionRequest, state: AccountDeletionStore.State, store: AccountDeletionStore) {
    val locale = appLocale()
    var asks by remember { mutableStateOf(false) }
    val date = wireInstantOrNull(request.scheduledFor)?.let { formatMoment(it, locale) }
    Subheading(stringResource(R.string.more_deletion_pending_title))
    Text(
        when {
            request.status != AccountDeletionStatus.PENDING -> stringResource(R.string.more_deletion_in_progress)
            date == null -> stringResource(R.string.more_deletion_pending_body)
            else -> stringResource(R.string.more_deletion_pending_until, date)
        },
    )
    if (request.status == AccountDeletionStatus.PENDING) {
        Button(onClick = { asks = true }, enabled = state.canCancel) {
            Text(stringResource(if (state.working == AccountDeletionStore.Working.CANCELLING) R.string.more_deletion_cancelling else R.string.more_deletion_cancel))
        }
    }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.more_deletion_cancel_title),
            paragraphs = listOf(stringResource(R.string.more_deletion_cancel_body)),
            dismissLabel = stringResource(R.string.more_close),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.more_deletion_cancel),
            isDestructive = false,
            onConfirm = {
                asks = false
                store.cancelDeletion()
            },
        )
    }
}

@Composable
private fun Consequences(overview: AccountDeletionOverview, state: AccountDeletionStore.State, store: AccountDeletionStore) {
    val days = overview.graceDays.coerceIn(0, Int.MAX_VALUE.toLong()).toInt()
    Text(stringResource(R.string.more_deletion_intro))
    Text(pluralStringResource(R.plurals.more_deletion_grace, days, days))
    Text(stringResource(R.string.more_deletion_signs_out))
    // Asked again after every change of what closes, and never kept with the window.
    var agreed by remember(overview.confirmWorkspaceIds) { mutableStateOf(emptySet<String>()) }
    if (overview.workspaces.isNotEmpty()) Subheading(stringResource(R.string.more_deletion_workspaces))
    overview.workspaces.forEach { workspace ->
        WorkspaceConsequence(
            workspace = workspace,
            mustAgree = workspace.id in overview.confirmWorkspaceIds,
            isAgreed = workspace.id in agreed,
            onAgree = { agreed = if (it) agreed + workspace.id else agreed - workspace.id },
        )
    }
    // An id to confirm that no row explains cannot be agreed to, so nothing can be submitted here.
    val unexplained = overview.confirmWorkspaceIds.any { id -> overview.workspaces.none { it.id == id } }
    HorizontalDivider()
    if (!overview.canSubmit || unexplained) {
        Subheading(stringResource(R.string.more_deletion_blocked_title))
        Text(stringResource(R.string.more_deletion_blocked_body))
        return
    }
    Proof(overview, state, store, agreed)
}

@Composable
private fun WorkspaceConsequence(workspace: AccountDeletionWorkspace, mustAgree: Boolean, isAgreed: Boolean, onAgree: (Boolean) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}) {
            Text(workspace.name, style = MaterialTheme.typography.bodyLarge)
            Supporting(stringResource(consequence(workspace.outcome)))
            val others = (workspace.memberCount ?: 0) - 1
            if (workspace.outcome == WorkspaceDeletionOutcome.CLOSE && others > 0) {
                val count = others.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
                Supporting(pluralStringResource(R.plurals.more_deletion_other_members, count, count))
            }
        }
        if (mustAgree) {
            Row(
                modifier = Modifier.fillMaxWidth().toggleable(isAgreed, role = Role.Checkbox, onValueChange = onAgree).heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Checkbox(checked = isAgreed, onCheckedChange = null)
                Text(stringResource(R.string.more_deletion_agree, workspace.name), Modifier.padding(start = 12.dp))
            }
        }
    }
}

@StringRes
private fun consequence(outcome: WorkspaceDeletionOutcome): Int = when (outcome) {
    WorkspaceDeletionOutcome.LEAVE -> R.string.more_deletion_leave
    WorkspaceDeletionOutcome.CLOSE -> R.string.more_deletion_close
    WorkspaceDeletionOutcome.BLOCKED_TRANSFER_OWNERSHIP -> R.string.more_deletion_blocked_transfer
    WorkspaceDeletionOutcome.BLOCKED_ACTIVE_SUBSCRIPTION -> R.string.more_deletion_blocked_subscription
    WorkspaceDeletionOutcome.UNKNOWN -> R.string.more_deletion_blocked_unknown
}

@Composable
private fun Proof(overview: AccountDeletionOverview, state: AccountDeletionStore.State, store: AccountDeletionStore, agreed: Set<String>) {
    val methods = overview.stepUpMethods.distinct().filter { it != StepUpMethod.UNKNOWN }
    // Neither the method nor the secret outlives the screen: what was typed is never saved with the window.
    var method by remember(methods) { mutableStateOf(methods.first()) }
    var secret by remember(method) { mutableStateOf("") }
    var asks by remember { mutableStateOf(false) }
    val byCode = method == StepUpMethod.EMAIL_CODE
    val proof = if (byCode) DeletionProof.EmailedCode(secret) else DeletionProof.Password(secret)
    Subheading(stringResource(R.string.more_deletion_proof_title))
    if (methods.size > 1) {
        Choices(methods.map { it to stringResource(if (it == StepUpMethod.EMAIL_CODE) R.string.more_deletion_by_code else R.string.more_deletion_by_password) }, method) { method = it }
    }
    if (byCode) {
        Supporting(stringResource(R.string.more_deletion_code_body))
        OutlinedButton(onClick = store::sendCode, enabled = state.canAct) {
            Text(stringResource(if (state.working == AccountDeletionStore.Working.SENDING_CODE) R.string.more_deletion_sending_code else R.string.more_deletion_send_code))
        }
    }
    OutlinedTextField(
        value = secret,
        onValueChange = { secret = it },
        label = { Text(stringResource(if (byCode) R.string.more_deletion_code else R.string.more_deletion_password)) },
        singleLine = true,
        visualTransformation = if (byCode) VisualTransformation.None else PasswordVisualTransformation(),
        // A password field also keeps what is typed out of the keyboard's suggestions.
        keyboardOptions = KeyboardOptions(
            keyboardType = if (byCode) KeyboardType.NumberPassword else KeyboardType.Password,
            autoCorrectEnabled = false,
            imeAction = ImeAction.Done,
        ),
        modifier = Modifier.fillMaxWidth(),
    )
    if (!agreed.containsAll(overview.confirmWorkspaceIds)) Supporting(stringResource(R.string.more_deletion_agree_first))
    Button(
        onClick = { asks = true },
        enabled = state.canSubmit(agreed, proof),
        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error, contentColor = MaterialTheme.colorScheme.onError),
    ) {
        Text(stringResource(if (state.working == AccountDeletionStore.Working.SUBMITTING) R.string.more_deletion_submitting else R.string.more_delete_account))
    }
    // A used code or a wrong password is typed again, not sent again by mistake.
    LaunchedEffect(state.notice) { if (state.notice != null && state.notice !is DeletionNotice.CodeSent && state.notice !is DeletionNotice.NotSent) secret = "" }
    if (asks) {
        val days = overview.graceDays.coerceIn(0, Int.MAX_VALUE.toLong()).toInt()
        val closing = overview.workspaces.filter { it.id in overview.confirmWorkspaceIds }.map { stringResource(R.string.more_deletion_agree, it.name) }
        ConfirmDialog(
            title = stringResource(R.string.more_deletion_confirm_title),
            paragraphs = listOf(pluralStringResource(R.plurals.more_deletion_grace, days, days)) + closing + stringResource(R.string.more_deletion_signs_out),
            dismissLabel = stringResource(R.string.more_deletion_keep),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.more_delete_account),
            onConfirm = {
                asks = false
                store.submit(agreed, proof)
            },
        )
    }
}
