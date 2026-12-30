import DeweeCore
import DeweeFeatures
import Foundation
import XCTest

enum RoomSample {
    static let me = "user-me"
    static let lan = "user-lan"

    static func room(_ id: String = "r1", epoch: Int = 1, role: String = "owner", kind: String = "room") -> [String: Any] {
        [
            "id": id, "name": kind == "dm" ? "" : "Design", "topic": "", "visibility": "private", "kind": kind,
            "status": "active", "role": role, "dm_peer_user_id": lan, "last_public_seq": 2, "last_read_public_seq": 2,
            "policy_epoch": epoch, "version": 1, "new_member_history": "none", "returning_member_history": "none",
            "updated_at": "2026-12-28T03:00:00Z",
        ]
    }

    static func message(
        _ id: String, seq: Int = 1, body: String = "hello", sender: String = lan, client: String? = nil,
        _ changes: [String: Any] = [:]
    ) -> [String: Any] {
        var message: [String: Any] = [
            "id": id, "room_id": "r1", "sender_kind": "human", "sender_user_id": sender, "visibility": "public",
            "body_md": body, "public_seq": seq, "anchor_public_seq": seq, "created_at": "2026-12-28T03:00:00Z",
        ]
        if let client { message["client_message_id"] = client }
        return message.merging(changes) { $1 }
    }

    static func details(epoch: Int = 1, role: String = "owner", agents: [[String: Any]] = []) -> [String: Any] {
        [
            "room": room(epoch: epoch, role: role),
            "members": [
                ["user_id": me, "role": role, "joined_at": "2026-12-28T03:00:00Z"],
                ["user_id": lan, "role": "member", "joined_at": "2026-12-28T03:00:00Z"],
            ],
            "agents": agents,
        ]
    }

    /// Newest first, as the server sends it.
    static func page(_ messages: [[String: Any]], epoch: Int = 1, next: String? = nil) -> [String: Any] {
        var page: [String: Any] = [
            "messages": messages, "snapshot_cursor": "snap-1", "policy_epoch": epoch, "last_public_seq": 2,
        ]
        if let next { page["next_cursor"] = next }
        return page
    }

    static func sync(_ messages: [[String: Any]] = [], cursor: String = "snap-2", epoch: Int = 1) -> [String: Any] {
        let events = messages.enumerated().map { index, message -> [String: Any] in
            ["type": "collab.message.created", "event_id": "e\(index)-\(cursor)", "message": message]
        }
        return ["events": events, "next_cursor": cursor, "has_more": false, "policy_epoch": epoch]
    }

    static let directory: [String: Any] = [
        "self_user_id": me, "users": [["user_id": me, "name": "Minh"], ["user_id": lan, "name": "Lan"]],
    ]

    static var list: [String: Any] { ["rooms": [room()], "self_user_id": me] }
}

extension XCTestCase {
    func roomCapabilities(agents: Bool = true, state: CapabilityState = .on) -> WorkspaceCapabilities {
        WorkspaceCapabilities(contractVersion: "1", features: [
            "collab": .init(state: state, children: agents ? ["agent_adapter": .init(state: .on)] : [:]),
        ])
    }

    /// A store with its list read and one room opened.
    @MainActor
    func openedRoom(
        _ transport: QueuedTransport, agents: Bool = true, role: String = "owner"
    ) async throws -> (RoomsStore, RoomConversation) {
        transport.on("POST rooms/directory", .json(200, RoomSample.directory))
        transport.on("POST rooms/list", .json(200, RoomSample.list))
        transport.on("POST rooms/get", .json(200, RoomSample.details(role: role)))
        transport.on("POST rooms/messages", .json(200, RoomSample.page(
            [RoomSample.message("m2", seq: 2), RoomSample.message("m1")], next: "older-1")))
        transport.on("POST rooms/sync", .json(200, RoomSample.sync()))
        transport.on("POST rooms/read", .json(200, ["ok": true]))
        let store = RoomsStore(try workspace(transport, capabilities: roomCapabilities(agents: agents)))
        await store.refresh()
        let room = store.conversation("r1")
        // A room does not keep its store alive; in the app the open workspace does.
        addTeardownBlock { @MainActor in store.close() }
        room.enter()
        return (store, room)
    }
}
