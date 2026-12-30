import DeweeCore
import DeweeTestSupport
import XCTest

final class RoomModelsTests: XCTestCase {
    private struct Vector {
        let schema: String
        let valid: Bool
        let body: [String: Any]
    }

    private func vectors() throws -> [Vector] {
        let data = try ConformanceFixtures.data("vectors/collab-v0.vectors.json")
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        return try rows.map {
            Vector(
                schema: try XCTUnwrap($0["schema"] as? String), valid: try XCTUnwrap($0["valid"] as? Bool),
                body: try XCTUnwrap($0["body"] as? [String: Any]))
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ body: [String: Any]) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: body))
    }

    func testEveryValidMessageAndEventVectorDecodes() throws {
        var seen = 0
        for vector in try vectors() where vector.valid {
            switch vector.schema {
            case "CollabMessage": XCTAssertNoThrow(try decode(RoomMessage.self, vector.body))
            case "RealtimeEnvelope": XCTAssertNotNil(try decode(RoomEvent.self, vector.body).message)
            default: continue
            }
            seen += 1
        }
        XCTAssertEqual(seen, 3)
    }

    func testAnUnknownSenderAndAnEventWithoutIDAreRefused() throws {
        for vector in try vectors() where !vector.valid {
            switch vector.schema {
            case "CollabMessage": XCTAssertThrowsError(try decode(RoomMessage.self, vector.body))
            case "RealtimeEnvelope": XCTAssertThrowsError(try decode(RoomEvent.self, vector.body))
            default: continue
            }
        }
    }

    /// The body a send makes is exactly the valid vector.
    func testTheSendBodyMatchesTheVectors() throws {
        for vector in try vectors() where vector.valid && vector.schema == "SendMessage" {
            let request = RoomSendRequest(
                roomID: try XCTUnwrap(vector.body["room_id"] as? String),
                body: try XCTUnwrap(vector.body["body_md"] as? String),
                clientMessageID: try XCTUnwrap(vector.body["client_message_id"] as? String),
                recipients: vector.body["recipient_user_ids"] as? [String] ?? [])
            let sent = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
            // The app always says who reads it.
            var expected = vector.body
            if expected["visibility"] == nil { expected["visibility"] = "public" }
            XCTAssertEqual(sent as NSDictionary, expected as NSDictionary)
        }
    }

    func testARoomKeepsItsTopicAndVisibility() throws {
        let room = try decode(Room.self, [
            "id": "r1", "kind": "room", "name": "Design", "topic": "Weekly review", "visibility": "workspace",
            "status": "active", "role": "admin", "last_public_seq": 0, "last_read_public_seq": 0, "policy_epoch": 1,
            "version": 3,
        ])
        XCTAssertEqual(room.topic, "Weekly review")
        XCTAssertEqual(room.visibility, .workspace)
    }

    func testARemovedMessageKeepsNoLinks() throws {
        let message = try decode(RoomMessage.self, [
            "id": "m1", "room_id": "r1", "sender_kind": "agent", "visibility": "addressed_private", "body_md": "",
            "public_seq": 4, "anchor_public_seq": 4, "created_at": "2026-12-28T03:00:00Z", "phase": "completed",
            "task_id": "t1", "trace_id": "x1", "approval_id": "a1",
        ])
        XCTAssertTrue(message.isRemoved)
        XCTAssertFalse(message.mayBeRepliedTo)
        XCTAssertNil(message.taskID)
        XCTAssertNil(message.approvalID)
        XCTAssertNil(message.phase)
        XCTAssertNil(message.publicSeq, "a private message has no public position")
    }
}
