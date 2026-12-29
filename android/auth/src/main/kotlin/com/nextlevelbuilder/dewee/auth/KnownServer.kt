package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.FeatureStatus
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities

/**
 * What one server was seen to know. It says nothing about the person, so it outlives a sign-in.
 *
 * @param read the scopes the server was seen to know; [write] stores them.
 */
class KnownServer(private val read: () -> Set<String>, private val write: (Set<String>) -> Unit) {
    val seen: Set<String> get() = read()

    /** Remembers which of [SCOPES] a capabilities answer of this server spoke of. */
    fun note(capabilities: WorkspaceCapabilities) {
        val shown = buildSet {
            if (capabilities.featureFlags != FeatureStatus.ABSENT) add(WORKSPACE_CONTROLS)
            for (group in listOf(CapabilityGroup.AGENTS, CapabilityGroup.ACTIVITY)) {
                if (capabilities.feature(group).state != FeatureState.UNSUPPORTED) add(group)
            }
        }
        val before = seen
        if (!before.containsAll(shown)) write(before + shown)
    }

    /**
     * A server that went back to an older release refuses the whole sign-in over a scope it no longer
     * knows, and only a signed-in app could learn that. So that refusal makes the next sign-in ask for
     * less; any other refusal says nothing about the scopes.
     */
    fun noteRefusedSignIn(error: String) {
        if (error == "invalid_scope") write(emptySet())
    }

    companion object {
        /** Workspace features and stopping a task. */
        const val WORKSPACE_CONTROLS = "workspace_controls"

        /** The scopes `/meta` has no switch for. */
        val SCOPES = listOf(WORKSPACE_CONTROLS, "agents", "activity")
    }
}
