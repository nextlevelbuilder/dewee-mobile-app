package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * `GET /workspaces/{id}/automation/status`, and what `pause-all` and `resume` answer: the
 * workspace-wide pause, what is running and today's spend. Counts, times and money only.
 */
@Serializable
data class AutomationState(
    /** A manual pause of the whole workspace is in force. */
    val active: Boolean,
    @SerialName("paused_at") val pausedAt: String? = null,
    /** Some item could not be paused, or restored after Resume. */
    @SerialName("partial_failure") val partialFailure: Boolean,
    /** Whether this person may pause and resume. A display hint: the Gateway checks again. */
    @SerialName("can_manage") val canManage: Boolean,
    val coverage: List<String>,
    val totals: AutomationTotals,
    val categories: Map<String, AutomationCategoryCounts>,
    /** Absent on the answer of a write and on older servers: not known, never zero. */
    val running: WireCount? = null,
    val spend: AutomationSpend? = null,
)

@Serializable
data class AutomationTotals(
    val paused: WireCount,
    val failed: WireCount,
    val restored: WireCount,
    @SerialName("skipped_modified") val skippedModified: WireCount,
    @SerialName("restore_failed") val restoreFailed: WireCount,
)

@Serializable
data class AutomationCategoryCounts(
    val running: WireCount,
    val paused: WireCount,
    val cancelled: WireCount,
)

/** What the workspace spent today and what it may spend. */
@Serializable
data class AutomationSpend(
    @SerialName("today_usd") val todayUsd: Double? = null,
    @SerialName("daily_cap_usd") val dailyCapUsd: Double? = null,
    /** False means the limit could not be read, which is not the same as having none. */
    @SerialName("cap_known") val capKnown: Boolean,
    @SerialName("budget_paused") val budgetPaused: Boolean,
) {
    val limit: DailyLimit
        get() = when {
            dailyCapUsd != null -> DailyLimit.Amount(dailyCapUsd)
            capKnown -> DailyLimit.None
            else -> DailyLimit.Unknown
        }
}

sealed interface DailyLimit {
    data class Amount(val usd: Double) : DailyLimit

    data object None : DailyLimit

    data object Unknown : DailyLimit
}

/** Body of `pause-all`. */
@Serializable
data class AutomationPauseRequest(val reason: String? = null) {
    init {
        require(reason == null || reason.length <= 500) { "reason is too long" }
    }
}
