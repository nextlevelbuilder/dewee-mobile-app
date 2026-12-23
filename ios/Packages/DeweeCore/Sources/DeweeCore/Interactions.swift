import Foundation

public enum InteractionKind: String, WireEnum, CaseIterable {
    case approval, consultation, takeover, unknown
}

public enum InteractionState: String, WireEnum, CaseIterable {
    case pending, approved, denied, responded, expired, cancelled, revoked, executing, completed, failed, unknown
}

public enum InteractionRisk: String, WireEnum, CaseIterable {
    case low, medium, high, critical
    /// The server gave no risk.
    case unset = ""
    case unknown
}

public enum InteractionDecision: String, Encodable, Equatable, Sendable, CaseIterable {
    case approve, deny, respond
    case askMore = "ask_more"
}

/// One question an agent asked a person, as `/workspaces/{id}/interactions` lists it.
public struct InteractionCase: Decodable, Equatable, Identifiable, Sendable {
    public struct Fact: Decodable, Equatable, Sendable {
        public let label: String
        public let value: String
        /// The server kept the value back. The person has not seen everything.
        public let withheld: Bool

        public init(label: String, value: String, withheld: Bool) {
            self.label = label
            self.value = value
            self.withheld = withheld
        }
    }

    public enum DeliveryStatus: String, WireEnum, CaseIterable {
        case pending, delivered, failed, expired
        case noVerifiedContact = "no_verified_contact"
        case unknown
    }

    public struct Delivery: Decodable, Equatable, Sendable {
        public let status: DeliveryStatus
        public let reason: String
    }

    /// Whether the command of an approved case ran.
    public struct CommandExecution: Decodable, Equatable, Sendable {
        /// Empty, `retry_redeemed`, `completed`, `failed`, or a newer code.
        public let outcome: String
        public let executedAt: RelayTime

        enum CodingKeys: String, CodingKey {
            case outcome
            case executedAt = "executed_at"
        }
    }

    public let id: String
    public let code: String
    public let kind: InteractionKind
    public let state: InteractionState
    public let agentID: String
    public let agentKey: String
    public let agentName: String
    public let actionKind: String
    /// Sent back with a decision so it can only apply to what was reviewed.
    public let actionHash: String
    public let actionSummary: String
    public let actionFacts: [Fact]
    public let risk: InteractionRisk
    public let deadline: RelayTime
    public let decision: String
    public let decidedBy: String
    public let decidedAt: RelayTime
    public let delivery: Delivery
    public let canDecide: Bool
    public let canAskMore: Bool
    public let traceID: String
    public let createdAt: RelayTime
    public let updatedAt: RelayTime
    public let commandExecution: CommandExecution?

    enum CodingKeys: String, CodingKey {
        case id, code, kind, state, risk, deadline, decision, delivery
        case agentID = "agent_id"
        case agentKey = "agent_key"
        case agentName = "agent_name"
        case actionKind = "action_kind"
        case actionHash = "action_hash"
        case actionSummary = "action_summary"
        case actionFacts = "action_facts"
        case decidedBy = "decided_by"
        case decidedAt = "decided_at"
        case canDecide = "can_decide"
        case canAskMore = "can_ask_more"
        case traceID = "trace_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case commandExecution = "command_execution"
    }
}

/// Answer of `GET /workspaces/{id}/interactions`.
public struct InteractionCaseList: Decodable, Equatable, Sendable {
    public let cases: ReadableList<InteractionCase>
    /// Opaque; sent back unchanged for the next page.
    public let nextCursor: String?
    /// The server left cases out.
    public let truncated: Bool

    enum CodingKeys: String, CodingKey {
        case cases, truncated
        case nextCursor = "next_cursor"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cases = try container.decode(ReadableList<InteractionCase>.self, forKey: .cases)
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor).flatMap { $0.isEmpty ? nil : $0 }
        truncated = container.readable(Bool.self, .truncated) ?? false
    }
}

/// One case in full. `summary` holds the fields the list also carries.
public struct InteractionCaseDetail: Decodable, Equatable, Identifiable, Sendable {
    public let summary: InteractionCase
    public let requesterUserID: String
    public let runID: String
    public let grantExpiresAt: RelayTime
    public let response: String
    public let executionResult: String
    public let executedAt: RelayTime
    public let closedReason: String
    public let closedAt: RelayTime

    public var id: String { summary.id }

    enum CodingKeys: String, CodingKey {
        case response
        case requesterUserID = "requester_user_id"
        case runID = "run_id"
        case grantExpiresAt = "grant_expires_at"
        case executionResult = "execution_result"
        case executedAt = "executed_at"
        case closedReason = "closed_reason"
        case closedAt = "closed_at"
    }

    public init(from decoder: Decoder) throws {
        summary = try InteractionCase(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requesterUserID = try container.decode(String.self, forKey: .requesterUserID)
        runID = try container.decode(String.self, forKey: .runID)
        grantExpiresAt = try container.decode(RelayTime.self, forKey: .grantExpiresAt)
        response = try container.decode(String.self, forKey: .response)
        executionResult = try container.decode(String.self, forKey: .executionResult)
        executedAt = try container.decode(RelayTime.self, forKey: .executedAt)
        closedReason = try container.decode(String.self, forKey: .closedReason)
        closedAt = try container.decode(RelayTime.self, forKey: .closedAt)
    }
}

/// `{"case": …}`, the answer of reading or deciding one case.
public struct InteractionCaseEnvelope: Decodable, Equatable, Sendable {
    public let detail: InteractionCaseDetail
    enum CodingKeys: String, CodingKey { case detail = "case" }
}
