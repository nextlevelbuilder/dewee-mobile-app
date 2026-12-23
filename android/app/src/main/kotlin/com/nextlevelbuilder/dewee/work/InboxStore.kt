package com.nextlevelbuilder.dewee.work

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalActionability
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.InteractionActions
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.core.actionabilityAt
import com.nextlevelbuilder.dewee.core.actionsAt
import com.nextlevelbuilder.dewee.network.InboxRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession
import com.nextlevelbuilder.dewee.workspace.problemOf
import java.time.Instant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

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

    /** How many items this person can act on at [now]: the number on the Inbox tab. */
    fun waitingForMe(now: Instant): Int =
        openApprovals(now).count { approval ->
            val open = approval.actionabilityAt(now, canDecideApprovals) as? ApprovalActionability.Open
            open != null && (open.canApprove || open.canDeny)
        } + openCases(now).count { it.actionsAt(now) != InteractionActions() }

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

    private suspend fun readApprovals(): ApprovalPage {
        if (session.access.value.role.canManageWorkspace) {
            try {
                return page(ApprovalScope.WORKSPACE)
            } catch (e: RelayError.Server) {
                if (e.kind != RelayErrorKind.DENIED) throw e
            }
        }
        return page(ApprovalScope.MINE)
    }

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
