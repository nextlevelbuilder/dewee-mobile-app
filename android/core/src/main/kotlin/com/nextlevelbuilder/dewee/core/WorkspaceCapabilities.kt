package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * `GET /workspaces/{id}/capabilities`. The Gateway decides; the app only reads. A group the
 * answer does not mention, or a state this build does not know, is treated as not usable.
 */
@Serializable
data class WorkspaceCapabilities(
    @SerialName("contract_version") val contractVersion: String,
    val features: Map<String, FeatureStatus> = emptyMap(),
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
    val state: FeatureState
        get() = FeatureState.fromWire(wireState)

    val isUsable: Boolean
        get() = state == FeatureState.ON

    fun child(name: String): FeatureStatus = children[name] ?: ABSENT

    companion object {
        val ABSENT = FeatureStatus(wireState = "unsupported", reason = "unsupported")
    }
}

enum class FeatureState(private val wire: String?) {
    ON("on"),
    OFF("off"),
    SCOPE_REQUIRED("scope_required"),
    FORBIDDEN("forbidden"),
    UNSUPPORTED("unsupported"),

    /** A state added after this build: fail closed. */
    UNKNOWN(null),
    ;

    companion object {
        fun fromWire(value: String): FeatureState = entries.firstOrNull { it.wire == value } ?: UNKNOWN
    }
}

/** Capability groups the relay reports today. */
object CapabilityGroup {
    const val CHAT = "chat"
    const val WORK = "work"
}
