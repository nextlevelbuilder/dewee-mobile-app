package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.Usage
import com.nextlevelbuilder.dewee.core.UsageCapPolicy
import com.nextlevelbuilder.dewee.core.UsageCapWindow
import com.nextlevelbuilder.dewee.core.UsageCaps
import com.nextlevelbuilder.dewee.core.UsageGroupBy
import com.nextlevelbuilder.dewee.core.UsageQuota
import com.nextlevelbuilder.dewee.core.UsageRange
import com.nextlevelbuilder.dewee.network.WorkspaceDataRelay
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneOffset

enum class UsagePeriod { THIS_MONTH, LAST_MONTH }

/** Null for the month so far: the server's own default range, so the app and the server agree on "now". */
fun UsagePeriod.range(now: Instant): UsageRange? = when (this) {
    UsagePeriod.THIS_MONTH -> null
    UsagePeriod.LAST_MONTH -> {
        val month = YearMonth.from(now.atOffset(ZoneOffset.UTC))
        UsageRange(month.minusMonths(1).firstInstant(), month.firstInstant())
    }
}

private fun YearMonth.firstInstant(): Instant = atDay(1).atStartOfDay().toInstant(ZoneOffset.UTC)

data class UsageChoice(
    val period: UsagePeriod = UsagePeriod.THIS_MONTH,
    val groupBy: UsageGroupBy = UsageGroupBy.AGENT,
)

/** What the workspace spent and may spend. Caps are changed through [SpendCapStore]; nothing is paid for here. */
class UsageStore(session: WorkspaceSession, relay: WorkspaceDataRelay, now: () -> Instant = Instant::now) {
    val spend = Selection<UsageChoice, Usage>(session) { relay.usage(session.workspaceId, it.period.range(now()), it.groupBy) }

    /** Only for an owner or admin; the server refuses everyone else, so a member never asks. */
    val caps = LiveRead<UsageCaps>(session) { relay.usageCaps(session.workspaceId) }

    val quota = LiveRead<UsageQuota>(session) { relay.usageQuota(session.workspaceId) }
}

/** Nothing was counted in the period at all; a period with tokens but no cost is not empty. */
val Usage.isUnused: Boolean
    get() = totalRequests == 0L && totalLlmCalls == 0L && totalCost == 0.0 && breakdown.isEmpty()

/** The use of [policy] in its current window, or null when the server reported none. */
fun UsageCaps.windowOf(policy: UsageCapPolicy): UsageCapWindow? = utilization.firstOrNull { it.policyId == policy.id }

/** A limit of zero refuses every run it covers. */
val UsageCapPolicy.refusesEveryRun: Boolean
    get() = enabled && (maxTokens == 0L || maxCostMicros == 0L)

/** How much of a limit is used, from 0 to 1, for a progress bar. */
fun usedShare(used: Long, limit: Long): Float =
    if (limit <= 0) 1f else (used.coerceAtLeast(0).toDouble() / limit).coerceAtMost(1.0).toFloat()
