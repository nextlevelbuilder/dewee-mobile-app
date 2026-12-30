import Foundation

/// The task objects are not detailed in the contract. Only an object with an id is a task; every
/// other field is read when it is there and has the expected type.
private func untyped(_ decoder: Decoder) throws -> (id: String, fields: JSONValue) {
    let fields = try JSONValue(from: decoder)
    guard let id = fields["id"]?.nonEmptyString else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "object without an id"))
    }
    return (id, fields)
}

private func progress(_ value: JSONValue?) -> Int {
    guard let number = value?.numberValue else { return 0 }
    return Int(min(100, max(0, number)).rounded())
}

/// A task's stored status.
public enum WorkTaskStatus: String, WireEnum, CaseIterable {
    case running, completed, failed, cancelled, unknown
}

/// What a task shows as. `outcomeUnknown` and `unknown` are never read as finished or as running.
public enum WorkTaskState: String, WireEnum, CaseIterable {
    case running, completed, failed, stopped, unknown
    case needsHuman = "needs_human"
    case outcomeUnknown = "outcome_unknown"
}

/// One of the member's own tasks from `/workspaces/{id}/tasks`.
public struct WorkTask: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let subject: String
    public let status: WorkTaskStatus
    /// The server's own display state wins over the stored status: a stored `completed` can still
    /// be waiting for a person, or have an outcome nobody knows. A display state new to this app
    /// is `unknown` and does not fall back to the status.
    public let state: WorkTaskState
    public let agentKey: String?
    public let description: String?
    /// The chat the task was started from, when the server says so.
    public let sessionKey: String?
    /// The run that works on it. Only some servers link a task to its run.
    public let runID: String?
    /// What it produced.
    public let result: String?
    /// Why it stopped or failed.
    public let stoppedReason: String?
    public let traceID: String?
    /// 0 to 100.
    public let progressPercent: Int
    public let progressStep: String?
    public let createdAt: Date?
    public let updatedAt: Date?
    public let completedAt: Date?

    public init(from decoder: Decoder) throws {
        let (id, fields) = try untyped(decoder)
        self.id = id
        subject = fields["subject"]?.stringValue ?? ""
        status = WorkTaskStatus(wire: fields["status"]?.stringValue)
        state = Self.state(display: fields["display_state"], status: status)
        agentKey = fields["agent_key"]?.nonEmptyString ?? fields["parent_agent_key"]?.nonEmptyString
        description = fields["description"]?.nonEmptyString
        sessionKey = fields["session_key"]?.nonEmptyString
        runID = fields["run_id"]?.nonEmptyString
        result = fields["result"]?.nonEmptyString
        stoppedReason = fields["stopped_reason"]?.nonEmptyString ?? fields["termination_reason"]?.nonEmptyString
        traceID = fields["trace"]?["trace_id"]?.nonEmptyString
        progressPercent = progress(fields["progress_percent"])
        progressStep = fields["progress_step"]?.nonEmptyString
        createdAt = RelayTime(json: fields["created_at"]).date
        updatedAt = RelayTime(json: fields["updated_at"]).date
        completedAt = RelayTime(json: fields["completed_at"]).date
    }

    private static func state(display: JSONValue?, status: WorkTaskStatus) -> WorkTaskState {
        switch display {
        case nil, .null, .string(""): break
        default: return WorkTaskState(wire: display?.stringValue)
        }
        switch status {
        case .running: return .running
        case .completed: return .completed
        case .failed: return .failed
        case .cancelled: return .stopped
        case .unknown: return .unknown
        }
    }
}

/// Answer of `GET /workspaces/{id}/tasks`.
public struct WorkTaskList: Decodable, Equatable, Sendable {
    public let tasks: ReadableList<WorkTask>
    public let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case tasks
        case hasMore = "has_more"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try container.decode(ReadableList<WorkTask>.self, forKey: .tasks)
        hasMore = container.readable(Bool.self, .hasMore) ?? false
    }
}

/// `{"task": …}`, the answer of reading or stopping one task.
public struct WorkTaskEnvelope: Decodable, Equatable, Sendable {
    public let task: WorkTask
}

public struct Team: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    /// Empty when the team has no name; the id is never shown in its place.
    public let name: String

    public init(from decoder: Decoder) throws {
        let (id, fields) = try untyped(decoder)
        self.id = id
        name = fields["name"]?.stringValue ?? ""
    }
}

public struct TeamList: Decodable, Equatable, Sendable {
    public let teams: ReadableList<Team>
}

public enum TeamTaskStatus: String, WireEnum, CaseIterable {
    case pending, completed, blocked, failed, cancelled, stale, unknown
    case inProgress = "in_progress"
    case inReview = "in_review"
}

/// One task of a team from `/workspaces/{id}/teams/{teamId}/tasks`.
public struct TeamTask: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    /// A short reference for people such as `T-142`, when there is one.
    public let reference: String?
    public let subject: String
    public let description: String?
    public let status: TeamTaskStatus
    /// 0 to 100.
    public let progressPercent: Int
    public let progressStep: String?
    public let ownerAgentKey: String?
    public let createdAt: Date?
    public let updatedAt: Date?

    public init(from decoder: Decoder) throws {
        let (id, fields) = try untyped(decoder)
        self.id = id
        reference = fields["identifier"]?.nonEmptyString
        subject = fields["subject"]?.stringValue ?? ""
        description = fields["description"]?.nonEmptyString
        status = TeamTaskStatus(wire: fields["status"]?.stringValue)
        progressPercent = progress(fields["progress_percent"])
        progressStep = fields["progress_step"]?.nonEmptyString
        ownerAgentKey = fields["owner_agent_key"]?.nonEmptyString
        createdAt = RelayTime(json: fields["created_at"]).date
        updatedAt = RelayTime(json: fields["updated_at"]).date
    }
}

public struct TeamTaskList: Decodable, Equatable, Sendable {
    public let tasks: ReadableList<TeamTask>
    public let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case tasks
        case hasMore = "has_more"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try container.decode(ReadableList<TeamTask>.self, forKey: .tasks)
        hasMore = container.readable(Bool.self, .hasMore) ?? false
    }
}

public struct TeamTaskEnvelope: Decodable, Equatable, Sendable {
    public let task: TeamTask
}

/// One recorded step of a run.
public struct RunTimelineItem: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let sequence: Int
    public let type: String
    public let status: String?
    public let title: String?
    public let toolName: String?
    public let createdAt: RelayTime

    enum CodingKeys: String, CodingKey {
        case id, type, status, title
        case sequence = "seq"
        case toolName = "tool_name"
        case createdAt = "created_at"
    }

    public init(
        id: String, sequence: Int, type: String, status: String? = nil, title: String? = nil,
        toolName: String? = nil, createdAt: RelayTime = RelayTime(nil)
    ) {
        self.id = id
        self.sequence = sequence
        self.type = type
        self.status = status
        self.title = title
        self.toolName = toolName
        self.createdAt = createdAt
    }
}

/// Answer of `GET /workspaces/{id}/runs/{runId}/timeline`.
public struct RunTimeline: Decodable, Equatable, Sendable {
    public let runID: String
    public let items: ReadableList<RunTimelineItem>
    public let hasMore: Bool
    /// The run's trace, named only when this sign-in may read it.
    public let traceID: String?

    enum CodingKeys: String, CodingKey {
        case items
        case traceID = "trace_id"
        case runID = "run_id"
        case hasMore = "has_more"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runID = try container.decode(String.self, forKey: .runID)
        items = try container.decode(ReadableList<RunTimelineItem>.self, forKey: .items)
        hasMore = try container.decode(Bool.self, forKey: .hasMore)
        // Anything but a trace id is no link, and never hides the steps.
        traceID = container.readable(String.self, .traceID).flatMap { UUID(uuidString: $0) == nil ? nil : $0.lowercased() }
    }

    public init(runID: String, items: [RunTimelineItem], hasMore: Bool, traceID: String? = nil) {
        self.traceID = traceID
        self.runID = runID
        self.items = ReadableList(items)
        self.hasMore = hasMore
    }
}
