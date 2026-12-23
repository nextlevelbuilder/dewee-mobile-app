import DeweeCore
import Foundation

/// Whose approvals a list or read covers.
public enum ApprovalScope: String, CaseIterable, Sendable {
    case mine, workspace
}

/// Approvals and interaction cases. Every decision carries the hash of what the person reviewed and
/// the caller's idempotency key; a 409 throws `ApprovalRefusal` or `InteractionRefusal` with the live state.
extension RelayClient {
    /// `GET /workspaces/{id}/approvals`
    public func approvals(
        workspaceID: String, scope: ApprovalScope = .mine, status: ApprovalStatus? = nil,
        limit: Int? = nil, offset: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> ApprovalList {
        guard status != .unknown else { throw RelayError.invalidInput("approval status") }
        try RelayInput.check(limit, in: 1...100, "limit")
        try RelayInput.check(offset, in: 0...10_000, "offset")
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "approvals"],
            query: RelayInput.query([
                ("scope", scope.rawValue), ("status", status?.rawValue),
                ("limit", limit.map(String.init)), ("offset", offset.map(String.init)),
            ])
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/approvals/{approvalId}`
    public func approval(
        workspaceID: String, approvalID: String, scope: ApprovalScope = .mine, tokens: AccessTokenProviding
    ) async throws -> Approval {
        try RelayInput.checkRecordID(approvalID, "approval id", maxLength: 119)
        let envelope: ApprovalEnvelope = try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "approvals", approvalID],
            query: RelayInput.query([("scope", scope.rawValue)])
        ), tokens: tokens)
        return envelope.approval
    }

    /// `POST …/approve`. `commandHash` is nil only for a workflow approval the relay sent without one. Set `confirmUnknownOutcome` only after the person confirmed the refusal
    /// `approval_prior_outcome_unknown`; that is a new action with a new key.
    public func approve(
        workspaceID: String, approvalID: String, commandHash: String?, reason: String? = nil,
        confirmUnknownOutcome: Bool = false, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> Approval {
        struct Body: Encodable {
            let command_hash: String?
            let reason: String?
            let confirm_unknown_outcome: Bool?
        }
        let reason = try RelayInput.text(reason, "reason", maxLength: 1000)
        return try await decideApproval(
            workspaceID, approvalID, "approve", hash: commandHash,
            body: Body(command_hash: commandHash, reason: reason, confirm_unknown_outcome: confirmUnknownOutcome ? true : nil),
            key: idempotencyKey, tokens: tokens
        )
    }

    /// `POST …/deny`; the reason is required.
    public func deny(
        workspaceID: String, approvalID: String, commandHash: String?, reason: String,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> Approval {
        struct Body: Encodable {
            let command_hash: String?
            let reason: String
        }
        guard let reason = try RelayInput.text(reason, "reason", maxLength: 1000) else {
            throw RelayError.invalidInput("reason")
        }
        return try await decideApproval(
            workspaceID, approvalID, "deny", hash: commandHash,
            body: Body(command_hash: commandHash, reason: reason), key: idempotencyKey, tokens: tokens
        )
    }

    private func decideApproval<Body: Encodable>(
        _ workspaceID: String, _ approvalID: String, _ action: String, hash: String?, body: Body, key: String,
        tokens: AccessTokenProviding
    ) async throws -> Approval {
        try RelayInput.checkRecordID(approvalID, "approval id", maxLength: 119)
        if let hash, !RelayInput.isPrintable(hash, maxLength: 256) { throw RelayError.invalidInput("command hash") }
        let envelope: ApprovalEnvelope = try await decide(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "approvals", approvalID, action],
            body: try JSONEncoder().encode(body), idempotencyKey: key
        ), liveKey: "approval", live: ApprovalLiveState.self, tokens: tokens)
        return envelope.approval
    }

    /// `GET /workspaces/{id}/interactions`; pass `nextCursor` back unchanged.
    public func interactions(
        workspaceID: String, state: InteractionState? = nil, kind: InteractionKind? = nil,
        limit: Int? = nil, cursor: String? = nil, tokens: AccessTokenProviding
    ) async throws -> InteractionCaseList {
        guard state != .unknown, kind != .unknown else { throw RelayError.invalidInput("interaction filter") }
        try RelayInput.check(limit, in: 1...100, "limit")
        try RelayInput.check(cursor: cursor)
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "interactions"],
            query: RelayInput.query([
                ("state", state?.rawValue), ("kind", kind?.rawValue), ("limit", limit.map(String.init)), ("cursor", cursor),
            ])
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/interactions/{caseId}`
    public func interaction(
        workspaceID: String, caseID: String, tokens: AccessTokenProviding
    ) async throws -> InteractionCaseDetail {
        try RelayInput.checkUUID(caseID, "case id")
        let envelope: InteractionCaseEnvelope = try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "interactions", caseID]
        ), tokens: tokens)
        return envelope.detail
    }

    /// `POST …/resolve`. `response` belongs to `.respond` and is required there.
    public func resolveInteraction(
        workspaceID: String, caseID: String, decision: InteractionDecision, expectedActionHash: String,
        response: String? = nil, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> InteractionCaseDetail {
        struct Body: Encodable {
            let decision: InteractionDecision
            let expected_action_hash: String
            let response: String?
        }
        try RelayInput.checkUUID(caseID, "case id")
        guard RelayInput.isPrintable(expectedActionHash, maxLength: 128) else { throw RelayError.invalidInput("action hash") }
        let response = try RelayInput.text(response, "response", maxLength: 4000)
        guard (decision == .respond) == (response != nil) else { throw RelayError.invalidInput("response") }
        let envelope: InteractionCaseEnvelope = try await decide(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "interactions", caseID, "resolve"],
            body: try JSONEncoder().encode(
                Body(decision: decision, expected_action_hash: expectedActionHash, response: response)
            ),
            idempotencyKey: idempotencyKey
        ), liveKey: "case", live: InteractionCaseDetail.self, tokens: tokens)
        return envelope.detail
    }
}
