package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.agents.AgentAdminStore
import com.nextlevelbuilder.dewee.agents.AgentChange
import com.nextlevelbuilder.dewee.agents.ChangePhase
import com.nextlevelbuilder.dewee.core.AgentChangeAnswer
import com.nextlevelbuilder.dewee.core.AgentChangeKind
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.NewAgent
import com.nextlevelbuilder.dewee.core.Oversight
import com.nextlevelbuilder.dewee.core.ToolGroup
import com.nextlevelbuilder.dewee.core.ToolPolicy
import com.nextlevelbuilder.dewee.core.ToolProfile
import com.nextlevelbuilder.dewee.core.wireInstantOrNull
import com.nextlevelbuilder.dewee.more.formatMoment
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.ui.ConfirmDialog
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.LoadStateView
import com.nextlevelbuilder.dewee.ui.appLocale
import com.nextlevelbuilder.dewee.ui.rememberLiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceAccess
import com.nextlevelbuilder.dewee.workspace.WorkspaceFeatures
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.WriteProblem

/** How changing agents is offered; the Gateway checks every change again. */
internal enum class AgentManagement {
    OFF,

    /** Only this sign-in lacks it: the entries show, and lead to signing in again. */
    SIGN_IN,

    ON,
}

internal fun agentManagement(access: WorkspaceAccess): AgentManagement = when {
    !access.role.canManageWorkspace -> AgentManagement.OFF
    access.isOn(CapabilityGroup.AGENTS) -> AgentManagement.ON
    // A new sign-in asks for `agents` only where workspace search shows the server is new enough.
    access.feature(CapabilityGroup.AGENTS) == FeatureState.SCOPE_REQUIRED && access.supports.workspaceSearch -> AgentManagement.SIGN_IN
    else -> AgentManagement.OFF
}

@Composable
internal fun agentManagement(session: WorkspaceSession): AgentManagement {
    val access by session.access.collectAsStateWithLifecycle()
    return agentManagement(access)
}

@Composable
internal fun canChangeAgents(session: WorkspaceSession): Boolean = agentManagement(session) == AgentManagement.ON

/** The stored change of one agent, forgotten once its success was seen and the screen left. */
@Composable
private fun rememberChange(store: AgentAdminStore, kind: AgentChangeKind, agent: String?): AgentChange? {
    val changes by store.changes.collectAsStateWithLifecycle()
    val id = AgentAdminStore.id(kind, agent)
    DisposableEffect(store, id) {
        onDispose { if (store.changes.value[id]?.phase == ChangePhase.Done) store.dismiss(id) }
    }
    return changes[id]?.takeUnless { it.isHidden }
}

/** The form is offered while nothing is under way or waiting. */
private val AgentChange?.allowsForm: Boolean get() = this == null || phase is ChangePhase.Failed

@Composable
private fun ChangeView(change: AgentChange?, store: AgentAdminStore, doneText: String, onOpen: (AppRoute) -> Unit, onDone: () -> Unit) {
    if (change == null) return
    val id = AgentAdminStore.id(change.kind, change.agent)
    when (val phase = change.phase) {
        ChangePhase.Sending -> Busy(stringResource(R.string.write_busy))
        ChangePhase.Done -> {
            Status(doneText)
            Button(onClick = {
                store.dismiss(id)
                onDone()
            }) { Text(stringResource(R.string.write_done)) }
        }
        is ChangePhase.Waiting -> {
            val approval = phase.approval
            Subheading(stringResource(R.string.agent_approval_title))
            if (approval.denyOnly) {
                Status(stringResource(R.string.agent_approval_deny_only))
                Button(onClick = { store.dismiss(id) }) { Text(stringResource(R.string.agent_approval_change)) }
                return
            }
            Status(
                stringResource(
                    when {
                        phase.askedAgain -> R.string.agent_approval_still_waiting
                        approval.selfDecided -> R.string.agent_approval_self
                        else -> R.string.agent_approval_other
                    },
                ),
            )
            wireInstantOrNull(approval.decisionDeadline)?.let {
                Supporting(stringResource(R.string.agent_approval_deadline, formatMoment(it, appLocale())))
            }
            approval.caseId?.let { case ->
                OutlinedButton(onClick = { onOpen(AppRoute.Case(case)) }) { Text(stringResource(R.string.agent_approval_open)) }
            }
            Button(onClick = { store.finish(id) }) { Text(stringResource(R.string.agent_approval_finish)) }
            TextButton(onClick = { store.dismiss(id) }) { Text(stringResource(R.string.agent_approval_discard)) }
        }
        is ChangePhase.Failed -> {
            val refusedApproval = change.approvalId != null && phase.problem == WriteProblem.DENIED
            FailureBanner(
                message = stringResource(if (refusedApproval) R.string.agent_approval_unusable else writeProblemText(phase.problem)),
                requestId = phase.requestId,
                actionLabel = stringResource(R.string.action_retry).takeIf { phase.problem.canRetry },
                onAction = { store.retry(id) },
                onDismiss = { store.dismiss(id) },
            )
        }
    }
}

@Composable
fun NewAgentScreen(session: WorkspaceSession, store: AgentAdminStore, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val change = rememberChange(store, AgentChangeKind.CREATE, null)
    var name by rememberSaveable { mutableStateOf("") }
    var emoji by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var budget by rememberSaveable { mutableStateOf("") }
    var asks by rememberSaveable { mutableStateOf(false) }
    val cents = budget.trim().replace(',', '.').toBigDecimalOrNull()?.movePointRight(2)
        ?.takeIf { it.signum() >= 0 && it.stripTrailingZeros().scale() <= 0 }?.toLong()
    val isBudgetValid = budget.isBlank() || cents != null
    val agent = NewAgent(name, emoji, description, cents)
    MoreDetail(stringResource(R.string.agent_new_title), onBack) {
        ScrollingText {
            if (!canChangeAgents(session)) {
                Text(stringResource(R.string.write_denied))
                return@ScrollingText
            }
            ChangeView(change, store, stringResource(R.string.agent_new_done), onOpen, onDone = onBack)
            if (!change.allowsForm) return@ScrollingText
            Field(name, { name = it.take(100) }, stringResource(R.string.agent_new_name))
            Field(emoji, { emoji = it.take(16) }, stringResource(R.string.agent_new_emoji))
            Field(description, { description = it.take(2000) }, stringResource(R.string.agent_new_description), lines = 3)
            Field(
                budget,
                { budget = it.take(10) },
                stringResource(R.string.agent_new_budget),
                keyboard = KeyboardType.Decimal,
                error = stringResource(R.string.agent_new_budget_invalid).takeIf { !isBudgetValid },
            )
            Supporting(stringResource(R.string.agent_new_note))
            Button(onClick = { asks = true }, enabled = agent.isValid && isBudgetValid) { Text(stringResource(R.string.agent_new_create)) }
        }
    }
    if (asks) {
        ConfirmDialog(
            title = stringResource(R.string.agent_new_confirm_title, name.trim()),
            paragraphs = listOf(stringResource(R.string.agent_new_confirm_body)),
            dismissLabel = stringResource(R.string.action_cancel_change),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.agent_new_create),
            isDestructive = false,
            onConfirm = {
                asks = false
                store.submit(AgentChangeKind.CREATE, null, agent.body())
            },
        )
    }
}

@Composable
internal fun Field(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    lines: Int = 1,
    keyboard: KeyboardType = KeyboardType.Text,
    error: String? = null,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        singleLine = lines == 1,
        minLines = lines,
        keyboardOptions = KeyboardOptions(keyboardType = keyboard),
        isError = error != null,
        supportingText = error?.let { { Text(it) } },
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
fun AgentToolsScreen(session: WorkspaceSession, features: WorkspaceFeatures, agent: String, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val store = features.agentAdmin
    val change = rememberChange(store, AgentChangeKind.TOOLS, agent)
    // A preview changes nothing; it is how the current rules and their version are read.
    val policy = rememberLiveRead(session, agent) {
        val answer = features.relay.changeAgent(session.workspaceId, AgentChangeKind.TOOLS, agent, ToolPolicy.preview(), IdempotencyKey.create())
        val body = (answer as? AgentChangeAnswer.Done)?.body ?: throw RelayError.Malformed(null, null)
        try {
            ToolPolicy.parse(body)
        } catch (e: IllegalArgumentException) {
            throw RelayError.Malformed(null, e)
        }
    }
    val state by policy.state.collectAsStateWithLifecycle()
    androidx.compose.runtime.LaunchedEffect(policy) { policy.ensureLoaded() }
    MoreDetail(stringResource(R.string.agent_tools_title), onBack) {
        if (!canChangeAgents(session)) {
            ScrollingText { Text(stringResource(R.string.write_denied)) }
            return@MoreDetail
        }
        LoadStateView(state, stringResource(R.string.agent_tools_title), stringResource(R.string.write_gone), onRetry = policy::refresh) { current ->
            ScrollingText {
                ChangeView(change, store, stringResource(R.string.agent_tools_done), onOpen, onDone = {})
                if (change.allowsForm) ToolForm(current) { body -> store.submit(AgentChangeKind.TOOLS, agent, body) }
            }
        }
    }
}

@Composable
private fun ToolForm(current: ToolPolicy, onSave: (kotlinx.serialization.json.JsonObject) -> Unit) {
    var profile by remember(current) { mutableStateOf(current.knownProfile) }
    var blocked by remember(current) { mutableStateOf(ToolGroup.entries.filter { it.wire in current.blocked }.toSet()) }
    var asks by remember(current) { mutableStateOf(false) }
    Subheading(stringResource(R.string.agent_tools_profile))
    if (current.knownProfile == null) Supporting(stringResource(R.string.agent_tools_custom))
    Choices(ToolProfile.entries.map { it to stringResource(profileName(it)) }, profile) { profile = it }
    Subheading(stringResource(R.string.agent_tools_blocks))
    ToolGroup.entries.forEach { group ->
        val isBlocked = group in blocked
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .toggleable(value = isBlocked, role = Role.Switch) { on -> blocked = if (on) blocked + group else blocked - group }
                .heightIn(min = 56.dp)
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(stringResource(blockName(group)), modifier = Modifier.weight(1f).padding(end = 16.dp))
            Switch(checked = isBlocked, onCheckedChange = null)
        }
    }
    Supporting(stringResource(R.string.agent_tools_note))
    val body = ToolPolicy.change(current, profile, blocked)
    Button(onClick = { asks = true }, enabled = body != null) { Text(stringResource(R.string.agent_tools_save)) }
    if (asks && body != null) {
        ConfirmDialog(
            title = stringResource(R.string.agent_tools_confirm_title),
            paragraphs = listOf(stringResource(R.string.agent_tools_confirm_body)),
            dismissLabel = stringResource(R.string.action_cancel_change),
            onDismiss = { asks = false },
            confirmLabel = stringResource(R.string.agent_tools_save),
            isDestructive = false,
            onConfirm = {
                asks = false
                onSave(body)
            },
        )
    }
}

private fun profileName(profile: ToolProfile): Int = when (profile) {
    ToolProfile.FULL -> R.string.agent_tools_full
    ToolProfile.CODING -> R.string.agent_tools_coding
    ToolProfile.MESSAGING -> R.string.agent_tools_messaging
    ToolProfile.MINIMAL -> R.string.agent_tools_minimal
}

private fun blockName(group: ToolGroup): Int = when (group) {
    ToolGroup.WEB -> R.string.agent_tools_block_web
    ToolGroup.COMMANDS -> R.string.agent_tools_block_commands
    ToolGroup.FILES -> R.string.agent_tools_block_files
    ToolGroup.MESSAGES -> R.string.agent_tools_block_messages
}

private enum class OversightChoice(val title: Int, val button: Int, val body: Int) {
    ASK(R.string.agent_oversight_ask_title, R.string.agent_oversight_ask, R.string.agent_oversight_ask_body),
    REPLACE(R.string.agent_oversight_replace_title, R.string.agent_oversight_replace, R.string.agent_oversight_replace_body),
    CLEAR(R.string.agent_oversight_clear_title, R.string.agent_oversight_clear, R.string.agent_oversight_clear_body),
}

/** The relay has no read of the rules in force, so the screen offers the two changes and says so. */
@Composable
fun AgentOversightScreen(session: WorkspaceSession, store: AgentAdminStore, agent: String, onOpen: (AppRoute) -> Unit, onBack: () -> Unit) {
    val change = rememberChange(store, AgentChangeKind.OVERSIGHT, agent)
    var asked by rememberSaveable { mutableStateOf<OversightChoice?>(null) }
    val hasOwnRules = (change?.phase as? ChangePhase.Failed)?.problem == WriteProblem.CONFLICT &&
        change.body.containsKey("expected_hash")
    MoreDetail(stringResource(R.string.agent_oversight_title), onBack) {
        ScrollingText {
            if (!canChangeAgents(session)) {
                Text(stringResource(R.string.write_denied))
                return@ScrollingText
            }
            Text(stringResource(R.string.agent_oversight_intro))
            Supporting(stringResource(R.string.agent_oversight_unread))
            ChangeView(change, store, stringResource(R.string.agent_oversight_done), onOpen, onDone = {})
            if (!change.allowsForm) return@ScrollingText
            if (hasOwnRules) {
                Status(stringResource(R.string.agent_oversight_has_rules))
                OutlinedButton(onClick = { asked = OversightChoice.REPLACE }) { Text(stringResource(R.string.agent_oversight_replace)) }
            }
            Button(onClick = { asked = OversightChoice.ASK }) { Text(stringResource(R.string.agent_oversight_ask)) }
            OutlinedButton(onClick = { asked = OversightChoice.CLEAR }) { Text(stringResource(R.string.agent_oversight_clear)) }
        }
    }
    asked?.let { choice ->
        ConfirmDialog(
            title = stringResource(choice.title),
            paragraphs = listOf(stringResource(choice.body)),
            dismissLabel = stringResource(R.string.action_cancel_change),
            onDismiss = { asked = null },
            confirmLabel = stringResource(choice.button),
            isDestructive = choice != OversightChoice.ASK,
            onConfirm = {
                asked = null
                val body = when (choice) {
                    OversightChoice.ASK -> Oversight.askFirst(onlyIfUnset = true)
                    OversightChoice.REPLACE -> Oversight.askFirst(onlyIfUnset = false)
                    OversightChoice.CLEAR -> Oversight.clear()
                }
                store.submit(AgentChangeKind.OVERSIGHT, agent, body)
            },
        )
    }
}
