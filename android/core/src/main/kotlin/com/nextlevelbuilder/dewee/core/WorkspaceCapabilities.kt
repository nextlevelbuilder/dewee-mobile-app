package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

/**
 * `GET /workspaces/{id}/capabilities`. The Gateway decides; the app only reads. A group the answer
 * does not mention reads as unsupported. A `state` or `reason` this build does not know makes only
 * that group or child not usable, wherever it appears; the rest of the answer still counts.
 */
@Serializable
data class WorkspaceCapabilities(
    @SerialName("contract_version") val contractVersion: String,
    val features: Map<String, FeatureStatus>,
    @SerialName("computer_use") val computerUse: FeatureStatus = FeatureStatus.ABSENT,
    @SerialName("feature_flags") val featureFlags: FeatureStatus = FeatureStatus.ABSENT,
    /** Read through [aiProcessor]: a malformed one must not cost the person the whole workspace. */
    @SerialName("ai_processor") private val processor: JsonElement? = null,
) {
    val aiProcessor: AiProcessor?
        get() = AiProcessor.read(processor)

    fun feature(group: String): FeatureStatus = features[group] ?: FeatureStatus.ABSENT

    fun isUsable(group: String): Boolean = feature(group).isUsable

    /** A child needs its own state and its group's state to be on. */
    fun isUsable(group: String, child: String): Boolean = feature(group).let { it.isUsable && it.child(child).isUsable }
}

@Serializable
data class FeatureStatus(
    @SerialName("state") val wireState: String,
    val reason: String? = null,
    val children: Map<String, FeatureStatus> = emptyMap(),
) {
    /** An unknown state, or an "on" with a reason this build cannot read, counts as unsupported. */
    val state: FeatureState
        get() {
            val known = FeatureState.fromWire(wireState) ?: return FeatureState.UNSUPPORTED
            return if (known == FeatureState.ON && !reasonIsKnown) FeatureState.UNSUPPORTED else known
        }

    val isUsable: Boolean
        get() = state == FeatureState.ON

    private val reasonIsKnown: Boolean
        get() = reason == null || reason in REASONS

    /** A child the answer leaves out follows a group that is not on; under an "on" group it is unsupported. */
    fun child(name: String): FeatureStatus =
        children[name] ?: if (isUsable) ABSENT else FeatureStatus(wireState, reason)

    companion object {
        private val REASONS = setOf("unsupported", "client_unavailable", "scope_required", "forbidden")

        val ABSENT = FeatureStatus(wireState = "unsupported", reason = "unsupported")
    }
}

enum class FeatureState(private val wire: String) {
    ON("on"),
    OFF("off"),
    SCOPE_REQUIRED("scope_required"),
    FORBIDDEN("forbidden"),
    UNSUPPORTED("unsupported"),
    ;

    companion object {
        fun fromWire(value: String): FeatureState? = entries.firstOrNull { it.wire == value }
    }
}

/** Capability groups of the contract. */
object CapabilityGroup {
    const val CHAT = "chat"
    const val WORK = "work"
    const val USAGE = "usage"
    const val KNOWLEDGE = "knowledge"
    const val ACTIVITY = "activity"
    const val CONNECTORS = "connectors"
    const val DEVICES = "devices"
    const val SEARCH = "search"
    const val AGENTS = "agents"
    const val SOURCES = "sources"
    const val ACTIONS = "actions"
    const val DEVBOX = "devbox"
    const val DEVBOX_CONTROL = "devbox_control"
    const val COLLAB = "collab"
}
