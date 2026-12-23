package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.DecisionOutcome
import com.nextlevelbuilder.dewee.core.FeatureFlagSource
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlag
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureFlags
import com.nextlevelbuilder.dewee.core.WorkspaceFeatureResult
import com.nextlevelbuilder.dewee.core.WorkspaceRole
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.WorkspaceControlRelay
import com.nextlevelbuilder.dewee.network.toDecisionOutcome
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** One change of a workspace feature, from the question to what the server answered. */
data class FeatureChange(
    val flag: WorkspaceFeatureFlag,
    /** On, off, or null to follow the server's own setting again. */
    val enabled: Boolean?,
    val isSending: Boolean = false,
    val outcome: DecisionOutcome? = null,
    val requestId: String? = null,
)

/**
 * The workspace's own feature switches. What is shown is always the server's value: a change shows
 * only after the server confirmed it, and after an unknown outcome the live value is read, never
 * sent again.
 */
class FeatureFlagsStore(private val session: WorkspaceSession, private val relay: WorkspaceControlRelay) {
    val flags = LiveRead<WorkspaceFeatureFlags>(session, isEmpty = { it.flags.isEmpty() }) { relay.featureFlags(session.workspaceId) }

    private val mutableChange = MutableStateFlow<FeatureChange?>(null)
    val change: StateFlow<FeatureChange?> = mutableChange.asStateFlow()

    fun ask(flag: WorkspaceFeatureFlag, enabled: Boolean?, ignoreOverrides: Boolean) {
        if (change.value?.isSending == true || enabled == flag.override) return
        if (!flag.isOfferedTo(session.access.value.role, ignoreOverrides)) return
        mutableChange.value = FeatureChange(flag, enabled)
    }

    fun dismiss() {
        mutableChange.value = null
    }

    /** Sends the change once. Only a change that provably never left the device is sent again. */
    fun confirm() {
        val asked = change.value ?: return
        if (asked.isSending || (asked.outcome != null && asked.outcome != DecisionOutcome.NotSent)) return
        val sending = asked.copy(isSending = true, outcome = null, requestId = null)
        mutableChange.value = sending
        session.scope.launch {
            val answered = try {
                val answer = session.confirmed { relay.setFeatureFlag(session.workspaceId, asked.flag.id, asked.enabled) }
                asked.copy(outcome = answer.outcomeOf(asked), requestId = null)
            } catch (e: RelayError) {
                asked.copy(outcome = e.toDecisionOutcome(), requestId = e.requestId)
            }
            if (change.value === sending) mutableChange.value = answered
        }
    }

    private fun WorkspaceFeatureResult.outcomeOf(asked: FeatureChange): DecisionOutcome =
        if (flag.id == asked.flag.id && flag.override == asked.enabled) DecisionOutcome.Resolved else DecisionOutcome.Unknown
}

/**
 * Whether to offer a change at all: only of a feature the workspace itself decides, never of one that
 * belongs to the whole server. The Gateway decides again when it is sent.
 */
fun WorkspaceFeatureFlag.isOfferedTo(role: WorkspaceRole, ignoreOverrides: Boolean): Boolean =
    scope == WORKSPACE_SCOPE && role.canManageWorkspace && canChange(ignoreOverrides) && WorkspaceFeatureFlag.isId(id)

/** Why a feature is not simply on or off by the workspace's own choice, most important first. */
enum class FeatureLimit { STOPPED, OVERRIDES_IGNORED, OFF_ON_SERVER, NEEDS_ANOTHER, UNKNOWN_SOURCE }

fun WorkspaceFeatureFlag.limit(ignoreOverrides: Boolean): FeatureLimit? = when {
    killed || source == FeatureFlagSource.KILL -> FeatureLimit.STOPPED
    ignoreOverrides -> FeatureLimit.OVERRIDES_IGNORED
    cappedBySystem -> FeatureLimit.OFF_ON_SERVER
    blockedBy.isNotEmpty() -> FeatureLimit.NEEDS_ANOTHER
    source == FeatureFlagSource.UNKNOWN -> FeatureLimit.UNKNOWN_SOURCE
    else -> null
}

private const val WORKSPACE_SCOPE = "tenant"
