import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest

final class RoomRoutesTests: XCTestCase {
    private func body<R>(_ call: RoomCall<R>) throws -> NSDictionary {
        let data = try JSONEncoder().encode(call.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    /// An update's body is exactly the contract's valid vector; the invalid ones miss what the call
    /// requires (a version) or takes from its caller (something to change).
    func testTheUpdateBodyMatchesTheVectors() throws {
        let data = try ConformanceFixtures.data("vectors/collab-v0.vectors.json")
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let updates = rows.filter { $0["schema"] as? String == "UpdateRoom" }
        XCTAssertEqual(updates.count, 3)
        for row in updates where row["valid"] as? Bool == true {
            let vector = try XCTUnwrap(row["body"] as? [String: Any])
            let call = RoomCall.update(
                roomID: try XCTUnwrap(vector["room_id"] as? String),
                expectedVersion: try XCTUnwrap(vector["expected_version"] as? Int),
                name: vector["name"] as? String, topic: vector["topic"] as? String,
                visibility: (vector["visibility"] as? String).flatMap(RoomListing.init))
            XCTAssertEqual(call.operation, "update")
            XCTAssertEqual(try body(call), vector as NSDictionary)
        }
    }

    /// The relay refuses a request with any key its closed schema does not name.
    func testEveryOperationSendsItsNameAndOnlyItsOwnFields() throws {
        func check<R>(_ call: RoomCall<R>, _ operation: String, _ expected: [String: Any]) throws {
            XCTAssertEqual(call.operation, operation)
            XCTAssertEqual(try body(call), expected as NSDictionary, operation)
        }
        try check(.directory, "directory", [:])
        try check(.list(), "list", [:])
        try check(.list(cursor: "c"), "list", ["cursor": "c"])
        try check(.create(name: "Team"), "create", ["name": "Team", "visibility": "private"])
        try check(.directMessage(userID: "u"), "dm", ["user_id": "u"])
        try check(.get(roomID: "r"), "get", ["room_id": "r"])
        try check(.addMember(roomID: "r", userID: "u", role: .member), "add_member", ["room_id": "r", "user_id": "u", "role": "member"])
        try check(.removeMember(roomID: "r", userID: "u"), "remove_member", ["room_id": "r", "user_id": "u"])
        try check(.history(roomID: "r", userID: "u", history: .newOnly), "history", ["room_id": "r", "user_id": "u", "history": "none"])
        try check(
            .defaults(roomID: "r", newMembers: .last20, returningMembers: .all, expectedVersion: 3), "defaults",
            ["room_id": "r", "new_member_history": "last_20", "returning_member_history": "all", "expected_version": 3])
        try check(
            .update(roomID: "r", expectedVersion: 4, topic: "", visibility: .membersOnly), "update",
            ["room_id": "r", "expected_version": 4, "topic": "", "visibility": "private"])
        try check(.addAgent(roomID: "r", agentKey: "a"), "add_agent", ["room_id": "r", "agent_key": "a"])
        try check(.removeAgent(roomID: "r", agentKey: "a"), "remove_agent", ["room_id": "r", "agent_key": "a"])
        try check(.messages(roomID: "r"), "messages", ["room_id": "r"])
        try check(.sync(roomID: "r", cursor: "c"), "sync", ["room_id": "r", "cursor": "c"])
        try check(.read(roomID: "r", publicSeq: 7), "read", ["room_id": "r", "public_seq": 7])
        try check(.accept(roomID: "r", taskID: "t"), "accept", ["room_id": "r", "task_id": "t"])
        try check(
            .send(RoomSendRequest(roomID: "r", body: "hi", clientMessageID: "c", replyToID: "m")), "send",
            ["room_id": "r", "body_md": "hi", "client_message_id": "c", "visibility": "public", "reply_to_message_id": "m"])
    }
}
