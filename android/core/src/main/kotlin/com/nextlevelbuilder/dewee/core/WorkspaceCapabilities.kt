package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * `GET /workspaces/{id}/capabilities`. The Gateway decides; the app only reads. `state` and
 * `reason` are closed: an unknown value rejects the whole answer, so it can never be read as on.
 * This applies to every group, including ones this build does not know: an unknown group with
 * known values is kept but unused, while a new `state` or `reason` value anywhere fails closed and
 * every tab reads as unavailable until the client learns it. A group the answer does not mention
 * reads as unsupported.
 */
@Serializable
data class WorkspaceCapabilities(
    @SerialName("contract_version") val contractVersion: String,
    val features: Map<String, FeatureStatus>,
) {
    fun feature(group: String): FeatureStatus = features[group] ?: FeatureStatus.ABSENT

    fun isUsable(group: String): Boolean = feature(group).isUsable
}

@Serializable
data class FeatureStatus(
    @SerialName("state") val wireState: String,
    val reason: String? = null,
    val children: Map<String, FeatureStatus> = emptyMap(),
) {
    init {
        require(FeatureState.fromWire(wireState) != null) { "state is not a known capability state" }
        require(reason == null || reason in REASONS) { "reason is not a known capability reason" }
    }

    val state: FeatureState
        get() = FeatureState.fromWire(wireState) ?: FeatureState.UNSUPPORTED

    val isUsable: Boolean
        get() = state == FeatureState.ON

    fun child(name: String): FeatureStatus = children[name] ?: ABSENT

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

/** Capability groups the app reads today. */
object CapabilityGroup {
    const val CHAT = "chat"
    const val WORK = "work"
}
