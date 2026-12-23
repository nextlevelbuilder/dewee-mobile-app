package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

enum class FeatureFlagSource(override val wire: String) : WireValue {
    KILL("kill"),
    SYSTEM("system"),
    OVERRIDE("override"),
    UNKNOWN("unknown"),
}

object FeatureFlagSourceSerializer :
    OpenEnumSerializer<FeatureFlagSource>("FeatureFlagSource", FeatureFlagSource.entries, FeatureFlagSource.UNKNOWN)

/** One workspace feature. [override] null follows the system value. */
@Serializable
data class WorkspaceFeatureFlag(
    val id: String,
    val group: String,
    val scope: String,
    val description: String,
    @SerialName("risk_note") val riskNote: String,
    val effective: Boolean,
    val override: Boolean?,
    @Serializable(with = FeatureFlagSourceSerializer::class) val source: FeatureFlagSource,
    val killed: Boolean,
    @SerialName("system_effective") val systemEffective: Boolean,
    @SerialName("capped_by_system") val cappedBySystem: Boolean,
    val parents: List<String>,
    @SerialName("blocked_by") val blockedBy: List<String>,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    /**
     * Whether a change is worth offering. A killed feature, or one decided by a source this build
     * does not know, is only shown.
     */
    fun canChange(ignoreOverrides: Boolean): Boolean =
        !killed && !ignoreOverrides && source != FeatureFlagSource.KILL && source != FeatureFlagSource.UNKNOWN

    companion object {
        private val FLAG_ID = Regex("^[a-z0-9_]{1,64}$")

        fun isId(value: String): Boolean = FLAG_ID.matches(value)
    }
}

@Serializable
data class WorkspaceFeatureFlags(
    val flags: List<WorkspaceFeatureFlag>,
    /** The server currently ignores every workspace override. */
    @SerialName("ignore_overrides") val ignoreOverrides: Boolean,
)

@Serializable
data class WorkspaceFeatureResult(
    val flag: WorkspaceFeatureFlag,
    @SerialName("ignore_overrides") val ignoreOverrides: Boolean,
)
