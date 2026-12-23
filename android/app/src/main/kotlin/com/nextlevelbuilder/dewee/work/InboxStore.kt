package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.problemOf
import java.time.Instant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/** One item of the queue: an approval, or a case an agent opened. */
sealed interface InboxEntry {
    /** Unique over both kinds. */
    val key: String
    val deadline: Instant?

    /** The screen that shows and decides it. */
    val route: AppRoute

    /** Whether this person has something to do about it at [now]. */
    fun waitsForMe(now: Instant): Boolean

    data class OfApproval(val approval: Approval, val canDecide: Boolean) : InboxEntry {
        override val key get() = "approval:${approval.id}"
        override val deadline get() = approval.expiresAt
        override val route get() = AppRoute.Approval(approval.id)

        override fun waitsForMe(now: Instant): Boolean {
            val open = approval.actionabilityAt(now, canDecide) as? ApprovalActionability.Open
            return open != null && (open.canApprove || open.canDeny)
        }
    }

    data class OfCase(val case: InteractionCase) : InboxEntry {
        override val key get() = "case:${case.id}"
        override val deadline get() = case.deadlineAt
        override val route get() = AppRoute.Case(case.id)

        override fun waitsForMe(now: Instant): Boolean = case.waitsForMe(now)
    }
}

/** What waits in the Inbox. One half may be missing; its problem then says so. */
data class InboxItems(
    val approvals: List<Approval>,
    val cases: List<InteractionCase>,
    /** The approvals are the whole workspace's, read by someone who may decide them. */
    val canDecideApprovals: Boolean,
    val hasMore: Boolean,
    val approvalsProblem: Problem? = null,
    val casesProblem: Problem? = null,
) {
    /** The approvals still open at [now], soonest deadline first. */
    fun openApprovals(now: Instant): List<Approval> = approvals
        .filter {
            when (it.actionabilityAt(now, canDecideApprovals)) {
                is ApprovalActionability.Open, ApprovalActionability.WaitingForOthers -> true
                ApprovalActionability.Expired, ApprovalActionability.Closed -> false
            }
        }
        .sortedBy { it.expiresAt ?: Instant.MAX }

    fun openCases(now: Instant): List<InteractionCase> = cases.filter { it.deadlineAt?.isAfter(now) != false }

    /** Everything open at [now] as one queue: what waits for this person first, then the soonest deadline. */
    fun queue(now: Instant): List<InboxEntry> =
        (openApprovals(now).map { InboxEntry.OfApproval(it, canDecideApprovals) } + openCases(now).map(InboxEntry::OfCase))
            .sortedWith(compareBy<InboxEntry> { !it.waitsForMe(now) }.thenBy { it.deadline ?: Instant.MAX })

    /** How many items this person can act on at [now]: the number on the Inbox tab. */
    fun waitingForMe(now: Instant): Int = queue(now).count { it.waitsForMe(now) }

    /** What to look at after [current]: the first other item that waits for this person. */
    fun nextAfter(current: AppRoute, now: Instant): AppRoute? =
        queue(now).firstOrNull { it.waitsForMe(now) && it.route != current && it.route.isValid }?.route

    val isEmpty: Boolean
        get() = approvals.isEmpty() && cases.isEmpty() && approvalsProblem == null && casesProblem == null
}

/**
 * The approvals and agent questions that are pending in the open workspace. An owner or admin
 * reads the workspace's approvals; everyone else, and an admin the server refuses, reads the ones
 * they asked for, which someone else decides.
 */
class InboxStore(private val session: WorkspaceSession, private val relay: InboxRelay) {
    val items = LiveRead(session, isEmpty = InboxItems::isEmpty) { read() }

    /**
     * The member's own requests that are no longer waiting, the latest first. Never the
     * workspace's: what became of another person's request is theirs to see.
     */
    val decided = LiveRead(session, isEmpty = List<Approval>::isEmpty) {
        relay.approvals(session.workspaceId, ApprovalScope.MINE, status = null, limit = PAGE, offset = 0).approvals
            .filter { it.status != ApprovalStatus.PENDING || it.expired }
            .sortedByDescending { it.resolvedAt ?: it.expiresAt ?: it.createdAt ?: Instant.MIN }
    }

    private suspend fun read(): InboxItems = coroutineScope {
        val approvals = async { half { readApprovals() } }
        val cases = async {
            half { relay.interactions(session.workspaceId, InteractionState.PENDING, kind = null, limit = PAGE, cursor = null) }
        }
        val (approvalPage, approvalError) = approvals.await()
        val (casePage, caseError) = cases.await()
        // With neither half there is nothing to show but the failure itself.
        if (approvalError != null && caseError != null) throw approvalError
        InboxItems(
            approvals = approvalPage?.approvals.orEmpty(),
            cases = casePage?.waiting().orEmpty(),
            canDecideApprovals = approvalPage?.scope == ApprovalScope.WORKSPACE,
            hasMore = (approvalPage?.approvals?.size ?: 0) >= PAGE || casePage?.hasMore == true,
            approvalsProblem = approvalError?.let(::problemOf),
            casesProblem = caseError?.let(::problemOf),
        )
    }

    private class ApprovalPage(val scope: ApprovalScope, val approvals: List<Approval>)

    private suspend fun readApprovals(): ApprovalPage = readAsManager(session) { page(it) }

    private suspend fun page(scope: ApprovalScope) =
        ApprovalPage(scope, relay.approvals(session.workspaceId, scope, ApprovalStatus.PENDING, PAGE, 0).approvals)

    private suspend fun <T> half(read: suspend () -> T): Pair<T?, RelayError?> = try {
        read() to null
    } catch (e: RelayError) {
        null to e
    }

    private companion object {
        const val PAGE = 50
    }
}
