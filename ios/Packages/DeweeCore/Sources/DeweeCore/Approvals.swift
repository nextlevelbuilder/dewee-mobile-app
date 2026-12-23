import Foundation

public enum ApprovalStatus: String, WireEnum, CaseIterable {
    case pending, approved, denied, expired, unknown
}

/// One approval request from `/workspaces/{id}/approvals`.
public struct Approval: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    /// Id carried by a chat approval card; empty from an older server.
    public let externalID: String
    public let approvalType: String
    public let agentID: String
    public let sessionKey: String
    public let requesterUserID: String
    /// A bounded preview. Never what would run.
    public let commandSummary: String
    /// The full command with secrets redacted; empty for approvals that run no command.
    public let command: String
    /// Sent back with a decision so it can only apply to what was reviewed.
    public let commandHash: String
    public let riskClass: String
    public let workingDirectory: String
    public let matchedRule: String
    public let requestReason: String
    public let expectedEffects: String
    public let status: ApprovalStatus
    public let displayState: String
    public let resolverUserID: String
    public let decisionReason: String
    public let executionOutcome: String
    public let createdAt: RelayTime
    public let updatedAt: RelayTime
    public let resolvedAt: RelayTime
    public let executedAt: RelayTime
    public let expiresAt: RelayTime
    public let expired: Bool
    public let actionable: Bool
    /// Approving may be offered. Denying may work even when this is false.
    public let approveAllowed: Bool
    /// Why approving is refused; a value new to this app is a refusal without a known reason.
    public let approveBlockedReason: String?
    public let evidence: [String: String]

    enum CodingKeys: String, CodingKey {
        case id, command, status, expired, actionable, evidence
        case externalID = "external_id"
        case approvalType = "approval_type"
        case agentID = "agent_id"
        case sessionKey = "session_key"
        case requesterUserID = "requester_user_id"
        case commandSummary = "command_summary"
        case commandHash = "command_hash"
        case riskClass = "risk_class"
        case workingDirectory = "working_directory"
        case matchedRule = "matched_rule"
        case requestReason = "request_reason"
        case expectedEffects = "expected_effects"
        case displayState = "display_state"
        case resolverUserID = "resolver_user_id"
        case decisionReason = "decision_reason"
        case executionOutcome = "execution_outcome"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case resolvedAt = "resolved_at"
        case executedAt = "executed_at"
        case expiresAt = "expires_at"
        case approveAllowed = "approve_allowed"
        case approveBlockedReason = "approve_blocked_reason"
    }

    /// What this is about in the server's words, to read before the exact command. Nil when they only
    /// repeat the command, also where they are cut short.
    public var preview: String? {
        let words = commandSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        var start = words[...]
        for ending in ["…", "..."] where start.hasSuffix(ending) { start = start.dropLast(ending.count) }
        let said = start.trimmingCharacters(in: .whitespacesAndNewlines)
        let repeats = command.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(said)
        return said.isEmpty || repeats ? nil : words
    }
}

/// Answer of `GET /workspaces/{id}/approvals`.
public struct ApprovalList: Decodable, Equatable, Sendable {
    public let approvals: ReadableList<Approval>
    public let total: Int
    public let contractVersion: String

    enum CodingKeys: String, CodingKey {
        case approvals, total
        case contractVersion = "contract_version"
    }
}

/// `{"approval": …}`, the answer of reading or deciding one approval.
public struct ApprovalEnvelope: Decodable, Equatable, Sendable {
    public let approval: Approval
}

/// The state of an approval inside a refused decision: enough to update a row. Who decided, the
/// command and its evidence are not in it; read the approval again for those.
public struct ApprovalLiveState: Decodable, Equatable, Sendable {
    public let id: String
    public let status: ApprovalStatus
    public let displayState: String
    public let expired: Bool
    public let actionable: Bool
    public let resolvedAt: RelayTime

    enum CodingKeys: String, CodingKey {
        case id, status, expired, actionable
        case displayState = "display_state"
        case resolvedAt = "resolved_at"
    }

    public init(id: String, status: ApprovalStatus, displayState: String, expired: Bool, actionable: Bool, resolvedAt: RelayTime) {
        self.id = id
        self.status = status
        self.displayState = displayState
        self.expired = expired
        self.actionable = actionable
        self.resolvedAt = resolvedAt
    }
}

/// An earlier approval of the same command whose run has no known result.
public struct PriorApproval: Decodable, Equatable, Sendable {
    public let id: String
    public let executedAt: RelayTime

    enum CodingKeys: String, CodingKey {
        case id
        case executedAt = "executed_at"
    }

    public init(id: String, executedAt: RelayTime) {
        self.id = id
        self.executedAt = executedAt
    }
}
