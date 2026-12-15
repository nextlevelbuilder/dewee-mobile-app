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
        agentKey = (try? container.decodeIfPresent(String.self, forKey: .agentKey)) ?? ""
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        updatedAt = (try? container.decodeIfPresent(String.self, forKey: .updatedAt)) ?? ""
        messageCount = (try? container.decodeIfPresent(Int.self, forKey: .messageCount)) ?? 0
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

    public init(id: String, role: Role, content: String, createdAt: String) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

/// One page of a chat's history, read forward from `cursor`.
///
/// A message whose role this app does not know is dropped while decoding (fail closed: it is
/// never shown), and the rest of the page is kept.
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
        cursor = try container.decode(String.self, forKey: .cursor)
        nextCursor = try container.decode(String.self, forKey: .nextCursor)
        reset = try container.decode(Bool.self, forKey: .reset)
        messages = try container.decode([RawMessage].self, forKey: .messages).compactMap(\.message)
    }

    private struct RawMessage: Decodable {
        let message: ChatHistoryMessage?

        enum CodingKeys: String, CodingKey {
            case id, role, content
            case createdAt = "created_at"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let id = try container.decode(String.self, forKey: .id)
            let role = try container.decode(String.self, forKey: .role)
            let content = try container.decode(String.self, forKey: .content)
            let createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
            if let known = ChatHistoryMessage.Role(rawValue: role), !id.isEmpty {
                message = ChatHistoryMessage(id: id, role: known, content: content, createdAt: createdAt)
            } else {
                message = nil
            }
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
/// documented ones are sent; `session_key` is omitted to start a new chat.
public struct ChatTurnRequest: Encodable, Equatable, Sendable {
    public let message: String
    public let sessionKey: String?

    enum CodingKeys: String, CodingKey {
        case message
        case sessionKey = "session_key"
    }

    public init(message: String, sessionKey: String?) {
        self.message = message
        self.sessionKey = sessionKey
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(message, forKey: .message)
        try container.encodeIfPresent(sessionKey, forKey: .sessionKey)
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

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case runID = "run_id"
    }

    public init(sessionKey: String, runID: String?) {
        self.sessionKey = sessionKey
        self.runID = runID
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sessionKey, forKey: .sessionKey)
        try container.encodeIfPresent(runID, forKey: .runID)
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
