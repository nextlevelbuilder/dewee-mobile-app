import Foundation

public enum ActivityOutcome: String, WireEnum, CaseIterable {
    case succeeded, failed, denied, unknown
}

/// One recorded action. The contract does not detail rows, so every part is read when present.
public struct ActivityRow: Decodable, Equatable, Sendable {
    public struct Actor: Equatable, Sendable {
        public let kind: String
        public let id: String?
        public let name: String?
    }

    public struct Target: Equatable, Sendable {
        public let type: String
        public let id: String?
    }

    public let at: Date?
    public let action: String
    public let outcome: ActivityOutcome
    public let target: Target?
    /// Who acted, and for whom, first to last.
    public let actors: [Actor]
    /// Id of the trace to open, when there is one.
    public let traceID: String?

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard let action = fields["action"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "row without an action"))
        }
        self.action = action
        at = RelayTime(json: fields["at"]).date
        outcome = ActivityOutcome(wire: fields["outcome"]?.stringValue)
        target = fields["target"].flatMap { target in
            target["type"]?.nonEmptyString.map { Target(type: $0, id: target["id"]?.nonEmptyString) }
        }
        actors = (fields["actor_chain"]?.arrayValue ?? []).compactMap { actor in
            actor["kind"]?.nonEmptyString.map {
                Actor(kind: $0, id: actor["id"]?.nonEmptyString, name: actor["name"]?.nonEmptyString)
            }
        }
        traceID = fields["trace_ref"]?.nonEmptyString
    }
}

/// Answer of `GET /workspaces/{id}/activity`.
public struct ActivityPage: Decodable, Equatable, Sendable {
    public let rows: ReadableList<ActivityRow>
    /// Opaque; sent back unchanged for the next page.
    public let nextCursor: String?
    /// How many sources could not be read, so a screen can say that the list is not complete.
    public let unavailableSourceCount: Int

    enum CodingKeys: String, CodingKey {
        case rows
        case nextCursor = "next_cursor"
        case unavailableSources = "unavailable_sources"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rows = try container.decode(ReadableList<ActivityRow>.self, forKey: .rows)
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor).flatMap { $0.isEmpty ? nil : $0 }
        unavailableSourceCount = container.readable([JSONValue].self, .unavailableSources)?.count ?? 0
    }
}

/// How one run went, step by step.
public struct RunTrace: Decodable, Equatable, Identifiable, Sendable {
    public struct Span: Equatable, Identifiable, Sendable {
        public let id: String
        public let parentID: String?
        public let type: String
        public let name: String
        public let status: String
        public let startedAt: Date?
        public let durationMS: Double?
        public let provider: String?
        public let model: String?
        public let toolName: String?
        /// The event of the hook the step ran, when it was one.
        public let hookEvent: String?
        public let hookDecision: String?
    }

    public let id: String
    public let name: String
    public let status: String
    public let stopReason: String?
    public let startedAt: Date?
    public let endedAt: Date?
    public let agentID: String?
    public let channel: String?
    public let durationMS: Double?
    public let cost: Double?
    public let inputTokens: Double?
    public let outputTokens: Double?
    /// How many steps the run had; `spans` may hold fewer.
    public let spanCount: Int
    public let spans: [Span]

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard let id = fields["id"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "trace without an id"))
        }
        self.id = id
        name = fields["name"]?.stringValue ?? ""
        status = fields["status"]?.stringValue ?? ""
        stopReason = fields["stop_reason"]?.nonEmptyString
        startedAt = RelayTime(json: fields["started_at"]).date
        endedAt = RelayTime(json: fields["ended_at"]).date
        agentID = fields["agent_id"]?.nonEmptyString
        channel = fields["channel"]?.nonEmptyString
        durationMS = fields["duration_ms"]?.numberValue
        cost = fields["cost"]?.numberValue
        inputTokens = fields["tokens"]?["input"]?.numberValue
        outputTokens = fields["tokens"]?["output"]?.numberValue
        spans = (fields["spans"]?.arrayValue ?? []).compactMap { span in
            guard let id = span["id"]?.nonEmptyString else { return nil }
            return Span(
                id: id, parentID: span["parent_id"]?.nonEmptyString,
                type: span["type"]?.stringValue ?? "", name: span["name"]?.stringValue ?? "",
                status: span["status"]?.stringValue ?? "", startedAt: RelayTime(json: span["started_at"]).date,
                durationMS: span["duration_ms"]?.numberValue, provider: span["provider"]?.nonEmptyString,
                model: span["model"]?.nonEmptyString, toolName: span["tool_name"]?.nonEmptyString,
                hookEvent: span["hook"]?["event"]?.nonEmptyString, hookDecision: span["hook"]?["decision"]?.nonEmptyString
            )
        }
        spanCount = max(fields["span_count"]?.intValue ?? 0, spans.count)
    }
}

public struct RunTraceEnvelope: Decodable, Equatable, Sendable {
    public let trace: RunTrace
}
