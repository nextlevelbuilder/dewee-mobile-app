import Foundation

/// Group and direct messages, as `POST /workspaces/{id}/rooms/{op}` sends and takes them
/// (`collab-v0.schema.json`, pinned in `contracts/manifest.json`).
public enum RoomKind: String, WireEnum, CaseIterable {
    case room, dm
    case unknown
}

public enum RoomStatus: String, WireEnum, CaseIterable {
    case active, archived, closed
    case unknown
}

/// Whether a group is kept to its members or marked for the workspace. The Gateway stores the mark;
/// reading and writing need membership either way.
public enum RoomListing: String, WireEnum, CaseIterable, Encodable {
    case membersOnly = "private"
    case workspace
    case unknown

    public static let choices: [RoomListing] = [.membersOnly, .workspace]
}

/// What a member may do in one room. Used only to choose what to show: the Gateway checks again.
public enum RoomRole: String, WireEnum, CaseIterable {
    case owner, admin, member, viewer, suggest
    case unknown

    public var mayPost: Bool { self == .owner || self == .admin || self == .member }
    public var mayManage: Bool { self == .owner || self == .admin }
}

/// How much of the earlier conversation someone who joins can read.
public enum RoomHistory: String, WireEnum, CaseIterable, Encodable {
    case newOnly = "none"
    case last20 = "last_20"
    case last100 = "last_100"
    case last500 = "last_500"
    case all
    case unknown

    /// The values that can be chosen.
    public static let choices: [RoomHistory] = [.newOnly, .last20, .last100, .last500, .all]
}

public struct Room: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: RoomKind
    /// Empty for a direct message, which is named by the other person.
    public let name: String
    public let topic: String
    public let visibility: RoomListing
    public let status: RoomStatus
    public let role: RoomRole
    public let peerUserID: String?
    public let lastPublicSeq: Int
    public let lastReadPublicSeq: Int
    public let policyEpoch: Int
    public let version: Int
    public let newMemberHistory: RoomHistory
    public let returningMemberHistory: RoomHistory

    public var unread: Int { max(0, lastPublicSeq - lastReadPublicSeq) }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, topic, visibility, status, role, version
        case peerUserID = "dm_peer_user_id"
        case lastPublicSeq = "last_public_seq"
        case lastReadPublicSeq = "last_read_public_seq"
        case policyEpoch = "policy_epoch"
        case newMemberHistory = "new_member_history"
        case returningMemberHistory = "returning_member_history"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeID(.id)
        kind = try container.decode(RoomKind.self, forKey: .kind)
        name = container.readable(String.self, .name) ?? ""
        topic = container.readable(String.self, .topic) ?? ""
        visibility = container.readable(RoomListing.self, .visibility) ?? .unknown
        status = container.readable(RoomStatus.self, .status) ?? .unknown
        role = container.readable(RoomRole.self, .role) ?? .unknown
        peerUserID = container.readable(String.self, .peerUserID)
        lastPublicSeq = try container.decode(Int.self, forKey: .lastPublicSeq)
        lastReadPublicSeq = try container.decode(Int.self, forKey: .lastReadPublicSeq)
        policyEpoch = try container.decode(Int.self, forKey: .policyEpoch)
        version = try container.decode(Int.self, forKey: .version)
        newMemberHistory = container.readable(RoomHistory.self, .newMemberHistory) ?? .unknown
        returningMemberHistory = container.readable(RoomHistory.self, .returningMemberHistory) ?? .unknown
    }
}

public struct RoomMember: Decodable, Equatable, Identifiable, Sendable {
    public let userID: String
    public let role: RoomRole
    public var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case role
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decodeID(.userID)
        role = container.readable(RoomRole.self, .role) ?? .unknown
    }
}

public struct RoomAgent: Decodable, Equatable, Identifiable, Sendable {
    /// What `@` addresses.
    public let key: String
    public let name: String
    public var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key = "agent_key"
        case name
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decodeID(.key)
        name = container.readable(String.self, .name) ?? ""
    }
}

public struct RoomPerson: Decodable, Equatable, Identifiable, Sendable {
    public let userID: String
    public let name: String
    public var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case name
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decodeID(.userID)
        name = try container.decode(String.self, forKey: .name)
    }
}

/// The workspace's members by name, and which of them is the person signed in.
public struct RoomDirectory: Decodable, Equatable, Sendable {
    public let users: ReadableList<RoomPerson>
    public let selfUserID: String
    /// The server lists only the first part of a very large workspace.
    public let truncated: Bool

    enum CodingKeys: String, CodingKey {
        case users, truncated
        case selfUserID = "self_user_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        users = try container.decode(ReadableList<RoomPerson>.self, forKey: .users)
        selfUserID = try container.decodeID(.selfUserID)
        truncated = container.readable(Bool.self, .truncated) ?? false
    }

    public func name(of userID: String?) -> String? {
        guard let userID else { return nil }
        return users.items.first { $0.userID == userID }?.name
    }
}

public struct RoomListPage: Decodable, Equatable, Sendable {
    public let rooms: ReadableList<Room>
    public let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case rooms
        case nextCursor = "next_cursor"
    }
}

public struct RoomResult: Decodable, Equatable, Sendable {
    public let room: Room
}

public struct RoomDetails: Decodable, Equatable, Sendable {
    public let room: Room
    public let members: ReadableList<RoomMember>
    public let agents: ReadableList<RoomAgent>
}

/// The answer of a write that says only that it was taken.
public struct RoomAccepted: Decodable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey { case ok }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Bool.self, forKey: .ok) else {
            throw DecodingError.dataCorruptedError(forKey: .ok, in: container, debugDescription: "not accepted")
        }
    }
}

/// One message of a room. A sender or visibility this app does not know makes it unreadable, since
/// it could not be shown honestly.
public struct RoomMessage: Decodable, Equatable, Identifiable, Sendable {
    public enum Sender: String, Decodable, Sendable { case human, agent, system }
    public enum Visibility: String, Decodable, Sendable {
        case everyone = "public"
        case addressedPrivate = "addressed_private"
        case system
    }

    public let id: String
    public let roomID: String
    public let sender: Sender
    public let visibility: Visibility
    /// Markdown. Empty exactly when the message was removed.
    public let body: String
    public let createdAt: Date
    public let publicSeq: Int?
    public let senderUserID: String?
    public let senderAgentKey: String?
    public let clientMessageID: String?
    public let replyToID: String?
    public let threadRootID: String?
    /// The links of an agent's answer. None of them once the message was removed.
    public let taskID: String?
    public let approvalID: String?
    public let phase: String?

    public var isRemoved: Bool { body.isEmpty }
    public var isPrivate: Bool { visibility == .addressedPrivate }
    public var mayBeRepliedTo: Bool { !isRemoved && visibility == .everyone }

    enum CodingKeys: String, CodingKey {
        case id, phase, visibility
        case roomID = "room_id"
        case sender = "sender_kind"
        case body = "body_md"
        case createdAt = "created_at"
        case publicSeq = "public_seq"
        case senderUserID = "sender_user_id"
        case senderAgentKey = "sender_agent_key"
        case clientMessageID = "client_message_id"
        case replyToID = "reply_to_message_id"
        case threadRootID = "thread_root_id"
        case taskID = "task_id"
        case approvalID = "approval_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decodeID(.id)
        let sender = try container.decode(Sender.self, forKey: .sender)
        let visibility = try container.decode(Visibility.self, forKey: .visibility)
        let body = try container.decode(String.self, forKey: .body)
        guard let date = ChatTimestamp.parse(try container.decode(String.self, forKey: .createdAt)) else {
            throw DecodingError.dataCorruptedError(forKey: .createdAt, in: container, debugDescription: "not a time")
        }
        func text(_ key: CodingKeys) -> String? {
            container.readable(String.self, key).flatMap { $0.isEmpty ? nil : $0 }
        }
        let kept = !body.isEmpty
        self.id = id
        roomID = try container.decodeID(.roomID)
        self.sender = sender
        self.visibility = visibility
        self.body = body
        createdAt = date
        publicSeq = visibility == .addressedPrivate ? nil : container.readable(Int.self, .publicSeq)
        senderUserID = text(.senderUserID)
        senderAgentKey = text(.senderAgentKey)
        clientMessageID = text(.clientMessageID)
        replyToID = text(.replyToID)
        threadRootID = text(.threadRootID)
        taskID = kept ? text(.taskID) : nil
        approvalID = kept && visibility == .addressedPrivate && sender == .agent ? text(.approvalID) : nil
        phase = kept ? text(.phase) : nil
    }
}

/// A page of a room, newest first. `snapshotCursor` is where `sync` continues from.
public struct RoomMessagesPage: Decodable, Equatable, Sendable {
    public let messages: ReadableList<RoomMessage>
    public let nextCursor: String?
    public let snapshotCursor: String
    public let policyEpoch: Int
    public let lastPublicSeq: Int

    enum CodingKeys: String, CodingKey {
        case messages
        case nextCursor = "next_cursor"
        case snapshotCursor = "snapshot_cursor"
        case policyEpoch = "policy_epoch"
        case lastPublicSeq = "last_public_seq"
    }
}

public struct RoomEvent: Decodable, Equatable, Sendable {
    public let type: String
    public let eventID: String
    public let message: RoomMessage?

    enum CodingKeys: String, CodingKey {
        case type, message
        case eventID = "event_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        eventID = try container.decodeID(.eventID)
        message = try container.decodeIfPresent(RoomMessage.self, forKey: .message)
        if type == "collab.message.created", message == nil {
            throw DecodingError.dataCorruptedError(forKey: .message, in: container, debugDescription: "no message")
        }
    }
}

public struct RoomSyncPage: Decodable, Equatable, Sendable {
    public let events: ReadableList<RoomEvent>
    public let nextCursor: String
    public let hasMore: Bool
    public let policyEpoch: Int

    enum CodingKeys: String, CodingKey {
        case events
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
        case policyEpoch = "policy_epoch"
    }
}

public struct RoomSendResult: Decodable, Equatable, Sendable {
    public let message: RoomMessage
    public let replayed: Bool
}

/// One message as it is sent. A retry sends this same value: the same `client_message_id` with
/// anything else different is refused.
public struct RoomSendRequest: Encodable, Equatable, Sendable {
    public static let longestBody = 32_768
    public static let mostRecipients = 100

    public let roomID: String
    public let body: String
    public let clientMessageID: String
    /// Empty for a message everyone in the room reads.
    public let recipients: [String]
    public let replyToID: String?

    public init(roomID: String, body: String, clientMessageID: String, recipients: [String] = [], replyToID: String? = nil) {
        self.roomID = roomID
        self.body = body
        self.clientMessageID = clientMessageID
        self.recipients = recipients
        self.replyToID = replyToID
    }

    enum CodingKeys: String, CodingKey {
        case visibility
        case roomID = "room_id"
        case body = "body_md"
        case clientMessageID = "client_message_id"
        case recipients = "recipient_user_ids"
        case replyToID = "reply_to_message_id"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(roomID, forKey: .roomID)
        try container.encode(body, forKey: .body)
        try container.encode(clientMessageID, forKey: .clientMessageID)
        if recipients.isEmpty {
            try container.encode("public", forKey: .visibility)
        } else {
            try container.encode("addressed_private", forKey: .visibility)
            try container.encode(recipients, forKey: .recipients)
        }
        try container.encodeIfPresent(replyToID, forKey: .replyToID)
    }
}
