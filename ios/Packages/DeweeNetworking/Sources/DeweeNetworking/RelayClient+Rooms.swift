import DeweeCore
import Foundation

/// One operation of `POST /workspaces/{id}/rooms/{op}`: its closed request body and what it answers.
public struct RoomCall<Response: Decodable & Sendable>: Sendable {
    public let operation: String
    let body: any Encodable & Sendable

    init(_ operation: String, _ body: any Encodable & Sendable) {
        self.operation = operation
        self.body = body
    }
}

private struct RoomBody: Encodable, Sendable {
    var roomID: String?
    var userID: String?
    var agentKey: String?
    var taskID: String?
    var role: String?
    var history: RoomHistory?
    var newMemberHistory: RoomHistory?
    var returningMemberHistory: RoomHistory?
    var expectedVersion: Int?
    var publicSeq: Int?
    var name: String?
    var topic: String?
    var visibility: String?
    var cursor: String?

    enum CodingKeys: String, CodingKey {
        case role, history, name, topic, visibility, cursor
        case roomID = "room_id"
        case userID = "user_id"
        case agentKey = "agent_key"
        case taskID = "task_id"
        case newMemberHistory = "new_member_history"
        case returningMemberHistory = "returning_member_history"
        case expectedVersion = "expected_version"
        case publicSeq = "public_seq"
    }
}

extension RoomCall where Response == RoomDirectory {
    public static var directory: Self { Self("directory", RoomBody()) }
}

extension RoomCall where Response == RoomListPage {
    public static func list(cursor: String? = nil) -> Self { Self("list", RoomBody(cursor: cursor)) }
}

extension RoomCall where Response == RoomResult {
    /// A new private group. The app offers no other visibility.
    public static func create(name: String) -> Self { Self("create", RoomBody(name: name, visibility: "private")) }

    public static func directMessage(userID: String) -> Self { Self("dm", RoomBody(userID: userID)) }

    /// Owner or admin, groups only. A field left nil stays as it is; an empty topic clears it. At
    /// least one of the three is given.
    public static func update(
        roomID: String, expectedVersion: Int, name: String? = nil, topic: String? = nil, visibility: RoomListing? = nil
    ) -> Self {
        Self("update", RoomBody(
            roomID: roomID, expectedVersion: expectedVersion, name: name, topic: topic,
            visibility: visibility?.rawValue))
    }

    public static func defaults(
        roomID: String, newMembers: RoomHistory, returningMembers: RoomHistory, expectedVersion: Int
    ) -> Self {
        Self("defaults", RoomBody(
            roomID: roomID, newMemberHistory: newMembers, returningMemberHistory: returningMembers,
            expectedVersion: expectedVersion))
    }
}

extension RoomCall where Response == RoomDetails {
    public static func get(roomID: String) -> Self { Self("get", RoomBody(roomID: roomID)) }
}

extension RoomCall where Response == RoomMessagesPage {
    public static func messages(roomID: String, cursor: String? = nil) -> Self {
        Self("messages", RoomBody(roomID: roomID, cursor: cursor))
    }
}

extension RoomCall where Response == RoomSyncPage {
    public static func sync(roomID: String, cursor: String) -> Self {
        Self("sync", RoomBody(roomID: roomID, cursor: cursor))
    }
}

extension RoomCall where Response == RoomSendResult {
    public static func send(_ request: RoomSendRequest) -> Self { Self("send", request) }
}

extension RoomCall where Response == RoomAccepted {
    public static func addMember(roomID: String, userID: String, role: RoomRole) -> Self {
        Self("add_member", RoomBody(roomID: roomID, userID: userID, role: role.rawValue))
    }

    public static func removeMember(roomID: String, userID: String) -> Self {
        Self("remove_member", RoomBody(roomID: roomID, userID: userID))
    }

    public static func history(roomID: String, userID: String, history: RoomHistory) -> Self {
        Self("history", RoomBody(roomID: roomID, userID: userID, history: history))
    }

    public static func addAgent(roomID: String, agentKey: String) -> Self {
        Self("add_agent", RoomBody(roomID: roomID, agentKey: agentKey))
    }

    public static func removeAgent(roomID: String, agentKey: String) -> Self {
        Self("remove_agent", RoomBody(roomID: roomID, agentKey: agentKey))
    }

    /// The read position only moves forward.
    public static func read(roomID: String, publicSeq: Int) -> Self {
        Self("read", RoomBody(roomID: roomID, publicSeq: publicSeq))
    }

    /// Accepts a result addressed privately to the person signed in.
    public static func accept(roomID: String, taskID: String) -> Self {
        Self("accept", RoomBody(roomID: roomID, taskID: taskID))
    }
}

extension RelayClient {
    /// `POST /workspaces/{id}/rooms/{op}`. No query string; nothing of the answer is cached.
    public func room<Response>(
        _ call: RoomCall<Response>, workspaceID: String, tokens: AccessTokenProviding
    ) async throws -> Response {
        try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "rooms", call.operation],
            body: try JSONEncoder().encode(call.body)
        ), tokens: tokens)
    }
}
