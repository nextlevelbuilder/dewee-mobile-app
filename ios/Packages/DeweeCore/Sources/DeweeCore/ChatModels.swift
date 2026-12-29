import Foundation

/// One of the member's own app chats from `GET /workspaces/{id}/sessions`.
///
/// `key` is opaque: it is sent back unchanged to follow, stream into or stop the chat, and never
/// parsed. `title` may be empty for a chat not yet named.
public struct ChatSessionSummary: Decodable, Equatable, Identifiable, Sendable {
    public let key: String
    public let agentKey: String
    public let title: String
    public let updatedAt: String
    public let messageCount: Int

    public var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, title
        case agentKey = "agent_key"
        case updatedAt = "updated_at"
        case messageCount = "message_count"
    }

    public init(key: String, agentKey: String, title: String, updatedAt: String, messageCount: Int) {
        self.key = key
        self.agentKey = agentKey
        self.title = title
        self.updatedAt = updatedAt
        self.messageCount = messageCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        guard !key.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .key, in: container, debugDescription: "empty session key")
        }
        agentKey = try container.decode(String.self, forKey: .agentKey)
        title = try container.decode(String.self, forKey: .title)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        messageCount = try container.decode(Int.self, forKey: .messageCount)
    }

    /// `updated_at` as a date, when the server sent a readable ISO 8601 time.
    public var updatedDate: Date? { ChatTimestamp.parse(updatedAt) }
}

public struct ChatSessionList: Decodable, Equatable, Sendable {
    public let sessions: [ChatSessionSummary]
    public let total: Int
    public let limit: Int
    public let offset: Int

    public init(sessions: [ChatSessionSummary], total: Int, limit: Int, offset: Int) {
        self.sessions = sessions
        self.total = total
        self.limit = limit
        self.offset = offset
    }
}

/// One stored message from `POST /workspaces/{id}/chat/history`.
public struct ChatHistoryMessage: Equatable, Sendable {
    public enum Role: String, Sendable {
        case user, assistant, tool
    }

    public let id: String
    public let role: Role
    public let content: String
    public let createdAt: String
    /// Files the agent delivered with this reply.
    public let files: [ChatFileRef]
    /// Files the person attached to this message, for display only.
    public let attachments: [ChatAttachment]

    public init(
        id: String, role: Role, content: String, createdAt: String,
        files: [ChatFileRef] = [], attachments: [ChatAttachment] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.files = files
        self.attachments = attachments
    }
}

/// One page of a chat's history, read forward from `cursor`.
///
/// Decoding follows `chat-history.schema.json` exactly, as Android does: a cursor is an opaque
/// bounded string that is only ever sent back, and a message of a role this app does not know
/// refuses the whole page (fail closed). A file entry that cannot be read is left out alone.
public struct ChatHistoryPage: Decodable, Equatable, Sendable {
    public let sessionKey: String
    public let cursor: String
    public let nextCursor: String
    /// The stored session was replaced: drop what is held and keep only this page.
    public let reset: Bool
    public let messages: [ChatHistoryMessage]

    enum CodingKeys: String, CodingKey {
        case cursor, reset, messages
        case sessionKey = "session_key"
        case nextCursor = "next_cursor"
    }

    public init(sessionKey: String, cursor: String, nextCursor: String, reset: Bool, messages: [ChatHistoryMessage]) {
        self.sessionKey = sessionKey
        self.cursor = cursor
        self.nextCursor = nextCursor
        self.reset = reset
        self.messages = messages
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = try container.decode(String.self, forKey: .sessionKey)
        cursor = try Self.decodeCursor(container, .cursor)
        nextCursor = try Self.decodeCursor(container, .nextCursor)
        reset = try container.decode(Bool.self, forKey: .reset)
        messages = try container.decode([RawMessage].self, forKey: .messages).map(\.message)
    }

    /// True for a cursor the schema allows. What it means is the server's business.
    public static func isCursor(_ value: String) -> Bool {
        value.unicodeScalars.count <= 512
    }

    private static func decodeCursor(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> String {
        let value = try container.decode(String.self, forKey: key)
        guard isCursor(value) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: "\(key.stringValue) is too long"
            )
        }
        return value
    }

    private struct RawMessage: Decodable {
        let message: ChatHistoryMessage

        enum CodingKeys: String, CodingKey {
            case id, role, content, attachments
            case createdAt = "created_at"
            case mediaRefs = "media_refs"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let id = try container.decode(String.self, forKey: .id)
            guard !id.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "id is empty")
            }
            let raw = try container.decode(String.self, forKey: .role)
            guard let role = ChatHistoryMessage.Role(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .role, in: container, debugDescription: "role '\(raw)' is not known"
                )
            }
            let files = role == .assistant ? container.readable(ReadableList<ChatFileRef>.self, .mediaRefs)?.items : nil
            let attachments = role == .user ? container.readable(ReadableList<ChatAttachment>.self, .attachments)?.items : nil
            message = ChatHistoryMessage(
                id: id, role: role,
                content: try container.decode(String.self, forKey: .content),
                createdAt: try container.decode(String.self, forKey: .createdAt),
                files: Array((files ?? []).prefix(ChatFileSafety.maxFilesPerReply)),
                attachments: Array((attachments ?? []).prefix(ChatFileSafety.maxFilesPerReply))
            )
        }
    }
}

/// Answer of `POST /workspaces/{id}/chat/abort`.
public struct ChatAbortResult: Decodable, Equatable, Sendable {
    /// False: nothing was running any more.
    public let aborted: Bool

    public init(aborted: Bool) {
        self.aborted = aborted
    }
}

/// Body of `POST /workspaces/{id}/chat/stream`. The relay rejects unknown keys, so only the
/// documented ones are sent; `session_key` is omitted to start a new chat, `agent_key` to use the
/// chat's own agent, and `media` when nothing is attached.
public struct ChatTurnRequest: Encodable, Equatable, Sendable {
    public let message: String
    public let sessionKey: String?
    public let agentKey: String?
    public let media: [ChatMediaUpload]
    /// Set on the turn that hands a setup card's answer to the agent; it carries no message.
    public let setupActionID: String?

    enum CodingKeys: String, CodingKey {
        case message, media
        case sessionKey = "session_key"
        case agentKey = "agent_key"
        case setupActionID = "setup_action_id"
    }

    public init(message: String, sessionKey: String?, agentKey: String? = nil, media: [ChatMediaUpload] = []) {
        self.message = message
        self.sessionKey = sessionKey
        self.agentKey = agentKey
        self.media = media
        setupActionID = nil
    }

    /// The continuation of a setup card in an existing chat.
    public init(continuing actionID: String, sessionKey: String, agentKey: String?) {
        message = ""
        self.sessionKey = sessionKey
        self.agentKey = agentKey
        media = []
        setupActionID = actionID
    }

    /// Whether the relay would take this message: a well-formed agent key, and at most ten
    /// uploads that fit their bounds.
    public var isSendable: Bool {
        (setupActionID == nil || (sessionKey?.isEmpty == false && message.isEmpty && media.isEmpty))
            && media.count <= ChatFileSafety.maxFilesPerMessage && media.allSatisfy(\.isSendable)
            && (agentKey.map(Self.isAgentKey) ?? true)
    }

    /// Lowercase letters, digits, `_` and `-`, at most 64, starting with a letter or digit.
    public static func isAgentKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        func isLetterOrDigit(_ byte: UInt8) -> Bool { (0x61...0x7A).contains(byte) || (0x30...0x39).contains(byte) }
        guard (1...64).contains(bytes.count), isLetterOrDigit(bytes[0]) else { return false }
        return bytes.allSatisfy { isLetterOrDigit($0) || $0 == 0x5F || $0 == 0x2D }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if setupActionID == nil { try container.encode(message, forKey: .message) }
        try container.encodeIfPresent(setupActionID, forKey: .setupActionID)
        try container.encodeIfPresent(sessionKey, forKey: .sessionKey)
        try container.encodeIfPresent(agentKey, forKey: .agentKey)
        if !media.isEmpty { try container.encode(media, forKey: .media) }
    }
}

/// Body of `POST /workspaces/{id}/chat/history`.
public struct ChatHistoryRequest: Encodable, Equatable, Sendable {
    public let sessionKey: String
    public let cursor: String?
    public let limit: Int?

    enum CodingKeys: String, CodingKey {
        case cursor, limit
        case sessionKey = "session_key"
    }

    public init(sessionKey: String, cursor: String?, limit: Int?) {
        self.sessionKey = sessionKey
        self.cursor = cursor
        self.limit = limit
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sessionKey, forKey: .sessionKey)
        try container.encodeIfPresent(cursor, forKey: .cursor)
        try container.encodeIfPresent(limit, forKey: .limit)
    }
}

/// Body of `POST /workspaces/{id}/chat/abort`: always the stopped chat's own key and run.
public struct ChatAbortRequest: Encodable, Equatable, Sendable {
    public let sessionKey: String
    public let runID: String?
    public let agentKey: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case runID = "run_id"
        case agentKey = "agent_key"
    }

    public init(sessionKey: String, runID: String?, agentKey: String? = nil) {
        self.sessionKey = sessionKey
        self.runID = runID
        self.agentKey = agentKey
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sessionKey, forKey: .sessionKey)
        try container.encodeIfPresent(runID, forKey: .runID)
        try container.encodeIfPresent(agentKey, forKey: .agentKey)
    }
}

/// Answer of `GET /workspaces/{id}/sessions/{key}/status`: whether the chat is being worked on now.
public struct ChatSessionStatus: Decodable, Equatable, Sendable {
    public let running: Bool
    public let runID: String?
    /// How the last run ended. Nil means unknown, never completed.
    public let lastRun: ChatLastRun?

    enum CodingKeys: String, CodingKey {
        case running
        case runID = "run_id"
        case lastRun = "last_run"
    }

    public init(running: Bool, runID: String?, lastRun: ChatLastRun? = nil) {
        self.running = running
        self.runID = runID
        self.lastRun = lastRun
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        running = try container.decode(Bool.self, forKey: .running)
        runID = try container.decodeIfPresent(String.self, forKey: .runID)
        // Advisory: one this app cannot read is unknown and never fails the answer. A run that is
        // live has not ended.
        lastRun = running ? nil : container.readable(ChatLastRun.self, .lastRun)
    }
}

/// How one run ended.
public struct ChatLastRun: Decodable, Equatable, Sendable {
    public enum Outcome: String, Decodable, Sendable {
        case completed, failed
        /// Stopped, taken over by a person, or ended by the server after a stop.
        case cancelled
    }

    /// The run that ended; only the run that was followed may be described with it.
    public let runID: String
    public let outcome: Outcome
    /// Only on some failures, and the set may grow.
    public let recoveryCode: String?
    public let recoveryAction: String?

    enum CodingKeys: String, CodingKey {
        case outcome
        case runID = "run_id"
        case recoveryCode = "recovery_code"
        case recoveryAction = "recovery_action"
    }

    public init(runID: String, outcome: Outcome, recoveryCode: String? = nil, recoveryAction: String? = nil) {
        self.runID = runID
        self.outcome = outcome
        self.recoveryCode = recoveryCode
        self.recoveryAction = recoveryAction
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        runID = try container.decodeID(.runID)
        outcome = try container.decode(Outcome.self, forKey: .outcome)
        recoveryCode = container.readable(String.self, .recoveryCode)
        recoveryAction = container.readable(String.self, .recoveryAction)
    }
}

/// ISO 8601 timestamps as the relay sends them, with or without fractional seconds.
public enum ChatTimestamp {
    public static func parse(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
