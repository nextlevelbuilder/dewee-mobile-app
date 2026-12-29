import Foundation

/// DevBoxes: the computers a workspace's agents run tasks on.
///
/// A list is read whole or not at all: a row that breaks the contract would otherwise leave a list
/// that passes for complete. States, sizes and runtimes are short identifiers from sets that may
/// grow; free text is refused.
public enum DevBoxState: String, CaseIterable, Sendable {
    case unprovisioned, provisioning, ready, sleeping, stopped, failed
    /// A state this app does not know. It is shown as unknown and offers nothing.
    case unknown
}

public enum DevBoxPreset: String, CaseIterable, Sendable {
    case small, medium, large, xlarge, unknown
}

public enum DevBoxRuntime: String, CaseIterable, Sendable {
    case claude, codex, pi, unknown
}

public enum DevBoxTaskState: String, CaseIterable, Sendable {
    case queued, running, succeeded, failed, cancelled, interrupted, unknown
}

/// What a person can ask of a DevBox.
public enum DevBoxAction: String, CaseIterable, Sendable {
    case wake, sleep, stop
}

public struct DevBox: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let state: DevBoxState
    public let preset: DevBoxPreset
    /// Names the box as it was read; sent back unchanged with an action.
    public let revision: String?
    /// Absent means no.
    public let canControl: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, state, preset, revision
        case canControl = "can_control"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeID(.id)
        name = try container.decode(String.self, forKey: .name)
        state = DevBoxState(rawValue: try container.decodeIdentifier(.state)) ?? .unknown
        preset = DevBoxPreset(rawValue: try container.decodeIdentifier(.preset)) ?? .unknown
        revision = try container.decodeIfPresent(String.self, forKey: .revision)
        if let revision, !revision.matches(#"\A[A-Za-z0-9_-]{1,128}\z"#) {
            throw DecodingError.dataCorruptedError(forKey: .revision, in: container, debugDescription: "not a revision")
        }
        // A value that is not a boolean is never read as permission.
        canControl = try container.decodeIfPresent(Bool.self, forKey: .canControl) ?? false
    }
}

/// Answer of `GET /workspaces/{id}/devboxes`.
public struct DevBoxList: Decodable, Equatable, Sendable {
    public let devboxes: [DevBox]
    /// The person may read more boxes than the list holds.
    public let truncated: Bool
}

/// Answer of `GET /workspaces/{id}/devboxes/{devbox_id}`.
public struct DevBoxEnvelope: Decodable, Equatable, Sendable {
    public let devbox: DevBox
}

/// One task of a DevBox. It never carries what was asked or what came out.
public struct DevBoxTask: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let runtime: DevBoxRuntime
    public let state: DevBoxTaskState
    public let createdAt: RelayTime
    public let startedAt: RelayTime?
    public let finishedAt: RelayTime?

    enum CodingKeys: String, CodingKey {
        case id, runtime, state
        case createdAt = "created_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeID(.id)
        runtime = DevBoxRuntime(rawValue: try container.decodeIdentifier(.runtime)) ?? .unknown
        state = DevBoxTaskState(rawValue: try container.decodeIdentifier(.state)) ?? .unknown
        createdAt = try container.decode(RelayTime.self, forKey: .createdAt)
        // Both must be there; null until the task starts and ends.
        startedAt = try container.decode(RelayTime?.self, forKey: .startedAt)
        finishedAt = try container.decode(RelayTime?.self, forKey: .finishedAt)
    }
}

/// Answer of `GET /workspaces/{id}/devboxes/{devbox_id}/tasks`, newest first.
public struct DevBoxTaskList: Decodable, Equatable, Sendable {
    public let tasks: [DevBoxTask]
    /// The most tasks the server puts in the list.
    public static let maxCount = 50
}

/// Body of wake, sleep and stop.
public struct DevBoxControlRequest: Encodable, Equatable, Sendable {
    public let revision: String
    /// Sent only after the person confirmed that running work may be interrupted.
    public let interruptTasks: Bool

    public init(revision: String, interruptTasks: Bool = false) {
        self.revision = revision
        self.interruptTasks = interruptTasks
    }

    enum CodingKeys: String, CodingKey {
        case revision
        case interruptTasks = "interrupt_tasks"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(revision, forKey: .revision)
        if interruptTasks { try container.encode(true, forKey: .interruptTasks) }
    }
}

/// Answer of wake, sleep and stop.
public struct DevBoxControlResult: Decodable, Equatable, Sendable {
    public let devbox: DevBox
    /// After sleep and stop: finished work still waits for its checks. Nil when not known.
    public let checksWaiting: Bool?

    enum CodingKeys: String, CodingKey {
        case devbox
        case checksWaiting = "checks_waiting"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        devbox = try container.decode(DevBox.self, forKey: .devbox)
        checksWaiting = container.readable(Bool.self, .checksWaiting)
    }
}

extension String {
    fileprivate func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}

extension KeyedDecodingContainer {
    fileprivate func decodeIdentifier(_ key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard value.matches(#"\A[a-z][a-z0-9_-]{0,31}\z"#) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "not an identifier")
        }
        return value
    }
}
