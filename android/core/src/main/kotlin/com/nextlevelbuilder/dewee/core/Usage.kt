package com.nextlevelbuilder.dewee.core

import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** `GET /usage`: read only. Costs are in [currency]; [dataThrough] is null when nothing was counted yet. */
@Serializable
data class Usage(
    val from: String,
    val to: String,
    val currency: String,
    @SerialName("cost_provenance") val costProvenance: CostProvenance,
    @SerialName("breakdown_group_by") val breakdownGroupBy: String,
    @SerialName("data_through") val dataThrough: String?,
    @SerialName("total_input_tokens") val totalInputTokens: WireCount,
    @SerialName("total_output_tokens") val totalOutputTokens: WireCount,
    @SerialName("total_cache_read_tokens") val totalCacheReadTokens: WireCount,
    @SerialName("total_cache_create_tokens") val totalCacheCreateTokens: WireCount,
    @SerialName("total_thinking_tokens") val totalThinkingTokens: WireCount,
    @SerialName("total_cost") val totalCost: Double,
    @SerialName("total_requests") val totalRequests: WireCount,
    @SerialName("total_llm_calls") val totalLlmCalls: WireCount,
    @SerialName("total_tool_calls") val totalToolCalls: WireCount,
    @SerialName("total_errors") val totalErrors: WireCount,
    @SerialName("avg_duration_ms") val averageDurationMs: Double,
    @SerialName("avg_ttft_ms") val averageFirstTokenMs: Double,
    @SerialName("ttft_count") val firstTokenCount: WireCount,
    val series: List<UsageSeriesPoint>,
    val breakdown: List<UsageBreakdownRow>,
)

/** How the cost was worked out. A status other than the server's plain total must be shown, not hidden. */
@Serializable
data class CostProvenance(
    val status: String,
    val currency: String,
)

@Serializable
data class UsageSeriesPoint(
    @SerialName("bucket_time") val bucketTime: String,
    @SerialName("input_tokens") val inputTokens: WireCount,
    @SerialName("output_tokens") val outputTokens: WireCount,
    @SerialName("cache_read_tokens") val cacheReadTokens: WireCount,
    @SerialName("cache_create_tokens") val cacheCreateTokens: WireCount,
    @SerialName("thinking_tokens") val thinkingTokens: WireCount,
    @SerialName("total_cost") val totalCost: Double,
    @SerialName("request_count") val requestCount: WireCount,
    @SerialName("llm_call_count") val llmCallCount: WireCount,
    @SerialName("tool_call_count") val toolCallCount: WireCount,
    @SerialName("error_count") val errorCount: WireCount,
    @SerialName("unique_users") val uniqueUsers: WireCount,
    @SerialName("avg_duration_ms") val averageDurationMs: Double,
    @SerialName("avg_ttft_ms") val averageFirstTokenMs: Double,
    @SerialName("ttft_count") val firstTokenCount: WireCount,
)

@Serializable
data class UsageBreakdownRow(
    val key: String,
    @SerialName("input_tokens") val inputTokens: WireCount,
    @SerialName("output_tokens") val outputTokens: WireCount,
    @SerialName("cache_read_tokens") val cacheReadTokens: WireCount,
    @SerialName("cache_create_tokens") val cacheCreateTokens: WireCount,
    @SerialName("total_cost") val totalCost: Double,
    @SerialName("request_count") val requestCount: WireCount,
    @SerialName("llm_call_count") val llmCallCount: WireCount,
    @SerialName("tool_call_count") val toolCallCount: WireCount,
    @SerialName("error_count") val errorCount: WireCount,
    @SerialName("avg_duration_ms") val averageDurationMs: Double,
) {
    /** The part of the total the server could not tie to a name. */
    val isUnattributed: Boolean
        get() = key.isEmpty()
}

enum class UsageGroupBy(override val wire: String) : WireValue {
    AGENT("agent"),
    PROVIDER("provider"),
    MODEL("model"),
    CHANNEL("channel"),
}

/** A half-open range `[from, to)` in whole seconds, as the relay reads it. */
data class UsageRange(val from: Instant, val to: Instant) {
    init {
        require(from.nano == 0 && to.nano == 0) { "usage range is not in whole seconds" }
        require(to.isAfter(from)) { "usage range is empty" }
        require(to.epochSecond - from.epochSecond <= MAX_SECONDS) { "usage range is longer than 366 days" }
    }

    private companion object {
        const val MAX_SECONDS = 366L * 24 * 3600
    }
}

@Serializable
data class UsageCaps(
    val policies: List<UsageCapPolicy>,
    val utilization: List<UsageCapWindow>,
)

/** One limit. A null target means it covers every value of that target; costs are in millionths of a US dollar. */
@Serializable
data class UsageCapPolicy(
    val id: String,
    @SerialName("agent_id") val agentId: String?,
    @SerialName("provider_id") val providerId: String?,
    @SerialName("provider_type") val providerType: String?,
    @SerialName("model_id") val modelId: String?,
    @SerialName("run_origin") val runOrigin: String?,
    val window: String,
    @SerialName("max_tokens") val maxTokens: WireCount?,
    @SerialName("max_cost_micros") val maxCostMicros: WireCount?,
    val source: String,
    val enabled: Boolean,
    val priority: WireCount,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String,
)

@Serializable
data class UsageCapWindow(
    @SerialName("policy_id") val policyId: String,
    @SerialName("window_start") val windowStart: String,
    @SerialName("window_end") val windowEnd: String,
    @SerialName("used_tokens") val usedTokens: WireCount,
    @SerialName("reserved_tokens") val reservedTokens: WireCount,
    @SerialName("used_cost_micros") val usedCostMicros: WireCount,
    @SerialName("reserved_cost_micros") val reservedCostMicros: WireCount,
)

@Serializable
data class UsageQuota(
    val enabled: Boolean,
    @SerialName("requests_today") val requestsToday: WireCount,
    @SerialName("input_tokens_today") val inputTokensToday: WireCount,
    @SerialName("output_tokens_today") val outputTokensToday: WireCount,
    @SerialName("cost_today") val costToday: Double,
    @SerialName("unique_users_today") val uniqueUsersToday: WireCount,
    val entries: List<QuotaEntry>,
)

@Serializable
data class QuotaEntry(
    val ref: String,
    val hour: QuotaWindow,
    val day: QuotaWindow,
    val week: QuotaWindow,
    @SerialName("user_id") val userId: String? = null,
)

@Serializable
data class QuotaWindow(
    val used: WireCount,
    val limit: WireCount,
)

/** What `POST`, `PATCH` answer: the cap as it now is. */
@Serializable
data class UsageCapWritten(val policy: UsageCapPolicy)

/** `DELETE /usage/caps/{id}`. */
@Serializable
data class UsageCapDeleted(val status: String) {
    init {
        require(status == "deleted") { "status is not deleted" }
    }
}

/** The server keeps this cap from an agent's monthly budget, where it is changed. */
val UsageCapPolicy.followsAgentBudget: Boolean
    get() = source == "agent_budget_monthly_cents"

/** The windows a new cap can count over. */
enum class CapWindow(override val wire: String) : WireValue {
    HOUR("hour"),
    DAY("day"),
    WEEK("week"),
    MONTH("month"),
}

/** Reads the limits a person types. Grouping marks are refused rather than guessed at. */
object CapAmounts {
    private val MONEY = Regex("([0-9]{1,9})(?:[.,]([0-9]{1,2}))?")
    private val COUNT = Regex("[0-9]{1,15}")

    /** US dollars with at most two decimals, after a point or a comma, in millionths; above zero. */
    fun costMicros(text: String): Long? {
        val match = MONEY.matchEntire(text.trim()) ?: return null
        val (whole, cents) = match.destructured
        return (whole.toLong() * 1_000_000 + cents.padEnd(2, '0').toLong() * 10_000).takeIf { it > 0 }
    }

    fun tokens(text: String): Long? = text.trim().takeIf(COUNT::matches)?.toLong()?.takeIf { it > 0 }
}
