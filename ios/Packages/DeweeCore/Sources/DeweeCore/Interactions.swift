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

/// The set options of a private question (`ui_action.choice`). The server sends them only to the person
/// it asks, in the detail of the case, and takes their ids as the answer.
public struct InteractionChoice: Equatable, Sendable {
    public struct Option: Decodable, Equatable, Identifiable, Sendable {
        public let id: String
        public let label: String
        public let description: String

        public init(id: String, label: String, description: String = "") {
            self.id = id
            self.label = label
            self.description = description
        }
    }

    public static let maxOptions = 100

    public let title: String
    public let body: String
    /// More than one option may be picked.
    public let multi: Bool
    public let options: [Option]

    public init(title: String, body: String, multi: Bool, options: [Option]) {
        self.title = title
        self.body = body
        self.multi = multi
        self.options = options
    }

    /// The answer for the picked options, their ids in the server's order joined by commas. Nil when
    /// nothing is picked, or more than the question takes.
    public func response(for picked: Set<String>) -> String? {
        let ids = options.map(\.id).filter(picked.contains)
        guard !ids.isEmpty, multi || ids.count == 1 else { return nil }
        return ids.joined(separator: ",")
    }

    /// The names of the options an answer picked; nil when it names one that is not here.
    public func labels(of response: String) -> [String]? {
        let labels = response.split(separator: ",", omittingEmptySubsequences: false).map { id in
            options.first { $0.id == id }.map(\.label)
        }
        return labels.contains(nil) ? nil : labels.compactMap { $0 }
    }

    /// All options or none: one that cannot be shown or sent would hide a real answer.
    var isAnswerable: Bool {
        (1...Self.maxOptions).contains(options.count)
            && Set(options.map(\.id)).count == options.count
            && options.allSatisfy {
                !$0.id.isEmpty && !$0.id.contains(",") && !$0.label.isEmpty
                    && $0.id == $0.id.trimmingCharacters(in: .whitespacesAndNewlines)
            }
    }
}

extension InteractionChoice: Decodable {
    enum CodingKeys: String, CodingKey { case title, body, multi, options }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        multi = try container.decode(Bool.self, forKey: .multi)
        options = try container.decode([Option].self, forKey: .options)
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
    /// Nil for any other case, for anyone but the person asked, and when it cannot be answered here.
    public let choice: InteractionChoice?

    public var id: String { summary.id }

    enum CodingKeys: String, CodingKey {
        case response, choice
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
        choice = container.readable(InteractionChoice.self, .choice).flatMap { $0.isAnswerable ? $0 : nil }
    }
}

/// `{"case": …}`, the answer of reading or deciding one case.
public struct InteractionCaseEnvelope: Decodable, Equatable, Sendable {
    public let detail: InteractionCaseDetail
    enum CodingKeys: String, CodingKey { case detail = "case" }
}
