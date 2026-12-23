package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.Approval
import com.nextlevelbuilder.dewee.core.ApprovalConflict
import com.nextlevelbuilder.dewee.core.ApprovalDecisionBody
import com.nextlevelbuilder.dewee.core.ApprovalEnvelope
import com.nextlevelbuilder.dewee.core.ApprovalList
import com.nextlevelbuilder.dewee.core.ApprovalScope
import com.nextlevelbuilder.dewee.core.ApprovalStatus
import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.InteractionCase
import com.nextlevelbuilder.dewee.core.InteractionConflict
import com.nextlevelbuilder.dewee.core.InteractionEnvelope
import com.nextlevelbuilder.dewee.core.InteractionKind
import com.nextlevelbuilder.dewee.core.InteractionList
import com.nextlevelbuilder.dewee.core.InteractionResolveBody
import com.nextlevelbuilder.dewee.core.InteractionState
import com.nextlevelbuilder.dewee.core.RelayJson
import okhttp3.HttpUrl

/**
 * What waits for a person. A refused decision throws [RelayError.ApprovalConflict] or
 * [RelayError.InteractionConflict] with the state as it stands; a retry after an unknown outcome
 * must pass the same key.
 */
interface InboxRelay {
    suspend fun approvals(
        workspaceId: String,
        scope: ApprovalScope,
        status: ApprovalStatus? = null,
        limit: Int = 50,
        offset: Int = 0,
    ): ApprovalList

    suspend fun approval(workspaceId: String, approvalId: String, scope: ApprovalScope): Approval

    suspend fun approve(workspaceId: String, approvalId: String, decision: ApprovalDecisionBody, key: IdempotencyKey): Approval

    suspend fun deny(workspaceId: String, approvalId: String, decision: ApprovalDecisionBody, key: IdempotencyKey): Approval

    suspend fun interactions(
        workspaceId: String,
        state: InteractionState? = null,
        kind: InteractionKind? = null,
        limit: Int = 50,
        cursor: String? = null,
    ): InteractionList

    suspend fun interaction(workspaceId: String, caseId: String): InteractionCase

    suspend fun resolveInteraction(
        workspaceId: String,
        caseId: String,
        decision: InteractionResolveBody,
        key: IdempotencyKey,
    ): InteractionCase
}

internal class InboxRoutes(private val calls: MemberCalls) : InboxRelay {
    override suspend fun approvals(
        workspaceId: String,
        scope: ApprovalScope,
        status: ApprovalStatus?,
        limit: Int,
        offset: Int,
    ): ApprovalList {
        require(status != ApprovalStatus.UNKNOWN) { "status is not one the server knows" }
        require(limit in 1..100 && offset in 0..10_000) { "page is out of range" }
        val url = calls.workspaceUrl(workspaceId, "approvals")
            .with("scope" to scope.wire, "status" to status?.wire, "limit" to limit, "offset" to offset)
        return calls.get(url, ApprovalList.serializer())
    }

    override suspend fun approval(workspaceId: String, approvalId: String, scope: ApprovalScope): Approval =
        calls.get(approvalUrl(workspaceId, approvalId).with("scope" to scope.wire), ApprovalEnvelope.serializer()).approval

    override suspend fun approve(
        workspaceId: String,
        approvalId: String,
        decision: ApprovalDecisionBody,
        key: IdempotencyKey,
    ): Approval = decide(approvalUrl(workspaceId, approvalId, "approve"), decision, key)

    override suspend fun deny(
        workspaceId: String,
        approvalId: String,
        decision: ApprovalDecisionBody,
        key: IdempotencyKey,
    ): Approval {
        require(!decision.reason.isNullOrBlank()) { "a denial needs a reason" }
        require(decision.confirmUnknownOutcome == null) { "only an approval confirms an unknown outcome" }
        return decide(approvalUrl(workspaceId, approvalId, "deny"), decision, key)
    }

    private suspend fun decide(url: HttpUrl, decision: ApprovalDecisionBody, key: IdempotencyKey): Approval = calls.post(
        url,
        jsonBody(ApprovalDecisionBody.serializer(), decision),
        ApprovalEnvelope.serializer(),
        key,
        conflict = { body, requestId ->
            val conflict = RelayJson.json.decodeFromString(ApprovalConflict.serializer(), body)
            RelayError.ApprovalConflict(conflict.error, requestId, conflict.approval)
        },
    ).approval

    override suspend fun interactions(
        workspaceId: String,
        state: InteractionState?,
        kind: InteractionKind?,
        limit: Int,
        cursor: String?,
    ): InteractionList {
        require(state != InteractionState.UNKNOWN && kind != InteractionKind.UNKNOWN) { "filter is not one the server knows" }
        require(limit in 1..100) { "page is out of range" }
        requireCursor(cursor)
        val url = calls.workspaceUrl(workspaceId, "interactions")
            .with("state" to state?.wire, "kind" to kind?.wire, "limit" to limit, "cursor" to cursor)
        return calls.get(url, InteractionList.serializer())
    }

    override suspend fun interaction(workspaceId: String, caseId: String): InteractionCase =
        calls.get(caseUrl(workspaceId, caseId), InteractionEnvelope.serializer()).case

    override suspend fun resolveInteraction(
        workspaceId: String,
        caseId: String,
        decision: InteractionResolveBody,
        key: IdempotencyKey,
    ): InteractionCase = calls.post(
        caseUrl(workspaceId, caseId, "resolve"),
        jsonBody(InteractionResolveBody.serializer(), decision),
        InteractionEnvelope.serializer(),
        key,
        conflict = { body, requestId ->
            val conflict = RelayJson.json.decodeFromString(InteractionConflict.serializer(), body)
            RelayError.InteractionConflict(conflict.error, requestId, conflict.case)
        },
    ).case

    private fun approvalUrl(workspaceId: String, approvalId: String, vararg action: String): HttpUrl {
        require(isRowId(approvalId)) { "approval id is malformed" }
        return calls.workspaceUrl(workspaceId, "approvals", approvalId, *action)
    }

    private fun caseUrl(workspaceId: String, caseId: String, vararg action: String): HttpUrl {
        require(isRowId(caseId)) { "case id is malformed" }
        return calls.workspaceUrl(workspaceId, "interactions", caseId, *action)
    }

    private companion object {
        private val ROW_ID = Regex("^[A-Za-z0-9._:-]{1,119}$")

        /** `.` and `..` would name another route. */
        fun isRowId(id: String): Boolean = ROW_ID.matches(id) && id != "." && id != ".."
    }
}
