import DeweeCore
import DeweeTestSupport
import XCTest

final class ChatModelsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ fixture: String) throws -> T {
        try JSONDecoder().decode(type, from: ConformanceFixtures.data(fixture))
    }

    func testSessionsDecodeWithEmptyTitleAndDates() throws {
        let list = try decode(ChatSessionList.self, "fixtures/http/sessions-ok.json")
        XCTAssertEqual(list.sessions.count, 2)
        XCTAssertEqual(list.sessions[0].title, "Báo cáo doanh thu tuần")
        XCTAssertEqual(list.sessions[0].agentKey, "super-agent")
        XCTAssertEqual(list.sessions[0].messageCount, 6)
        XCTAssertNotNil(list.sessions[0].updatedDate)
        XCTAssertEqual(list.sessions[1].title, "", "an unnamed chat keeps its empty title; the UI shows a fallback")
        XCTAssertEqual(list.sessions[0].id, list.sessions[0].key)
    }

    func testSessionsEmptyAndUnknownFields() throws {
        XCTAssertTrue(try decode(ChatSessionList.self, "fixtures/http/sessions-empty.json").sessions.isEmpty)
        let list = try decode(ChatSessionList.self, "fixtures/http/sessions-unknown-optional-field.json")
        XCTAssertEqual(list.sessions.map(\.title), ["Weekly plan"])
    }

    func testSessionWithoutKeyIsRefused() {
        XCTAssertThrowsError(try decode(ChatSessionList.self, "fixtures/http/sessions-reject-missing-key.json"))
    }

    func testHistoryDecodesRolesAndCursors() throws {
        let page = try decode(ChatHistoryPage.self, "fixtures/http/chat-history-ok.json")
        XCTAssertEqual(page.cursor, "0")
        XCTAssertEqual(page.nextCursor, "4")
        XCTAssertFalse(page.reset)
        XCTAssertEqual(page.messages.map(\.role), [.user, .tool, .assistant])
        XCTAssertEqual(page.messages.map(\.id), ["m0", "m1", "m3"])
        XCTAssertTrue(page.messages[2].content.contains("```sql"))
    }

    func testHistoryResetAllowsEmptyCreatedAt() throws {
        let page = try decode(ChatHistoryPage.self, "fixtures/http/chat-history-reset.json")
        XCTAssertTrue(page.reset)
        XCTAssertEqual(page.messages.first?.createdAt, "")
    }

    func testHistoryRefusesUnknownRoleLikeAndroid() {
        // The schema closes `role`; both platforms refuse the page rather than guess.
        XCTAssertThrowsError(try decode(ChatHistoryPage.self, "fixtures/http/chat-history-reject-unknown-role.json"))
    }

    func testHistoryKeepsAnOpaqueCursorUnchanged() throws {
        let page = try decode(ChatHistoryPage.self, "fixtures/http/chat-history-opaque-cursor.json")
        XCTAssertEqual(page.cursor, "c1.eyJwIjoxMn0_-synthetic")
        XCTAssertEqual(page.nextCursor, "c1.eyJwIjoyNH0_-synthetic")
        XCTAssertThrowsError(try decode(ChatHistoryPage.self, "fixtures/http/chat-history-reject-overlong-cursor.json"))
        XCTAssertTrue(ChatHistoryPage.isCursor(String(repeating: "c", count: 512)))
        XCTAssertFalse(ChatHistoryPage.isCursor(String(repeating: "c", count: 513)))
    }

    func testSessionWithoutMessageCountIsRefusedLikeAndroid() {
        XCTAssertThrowsError(try decode(ChatSessionList.self, "fixtures/http/sessions-reject-missing-message-count.json"))
    }

    func testHistoryRefusesNumericCursor() {
        XCTAssertThrowsError(try decode(ChatHistoryPage.self, "fixtures/http/chat-history-reject-numeric-cursor.json"))
    }

    func testAbortAnswers() throws {
        XCTAssertTrue(try decode(ChatAbortResult.self, "fixtures/http/chat-abort-ok.json").aborted)
        XCTAssertFalse(try decode(ChatAbortResult.self, "fixtures/http/chat-abort-nothing-running.json").aborted)
        XCTAssertThrowsError(try decode(ChatAbortResult.self, "fixtures/http/chat-abort-reject-missing-aborted.json"))
    }

    func testRequestBodiesSendOnlyDocumentedKeys() throws {
        func json<T: Encodable>(_ value: T) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(ChatTurnRequest(message: "Xin chào", sessionKey: nil)), #"{"message":"Xin chào"}"#)
        XCTAssertEqual(try json(ChatTurnRequest(message: "hi", sessionKey: "s1")), #"{"message":"hi","session_key":"s1"}"#)
        XCTAssertEqual(
            try json(ChatHistoryRequest(sessionKey: "s1", cursor: "4", limit: 200)),
            #"{"cursor":"4","limit":200,"session_key":"s1"}"#
        )
        XCTAssertEqual(try json(ChatHistoryRequest(sessionKey: "s1", cursor: nil, limit: nil)), #"{"session_key":"s1"}"#)
        XCTAssertEqual(try json(ChatAbortRequest(sessionKey: "s1", runID: "r1")), #"{"run_id":"r1","session_key":"s1"}"#)
        XCTAssertEqual(try json(ChatAbortRequest(sessionKey: "s1", runID: nil)), #"{"session_key":"s1"}"#)
    }

    func testChatChildCapabilitiesFollowTheGroup() throws {
        let caps = try decode(WorkspaceCapabilities.self, "fixtures/http/capabilities-ok.json")
        let chat = try XCTUnwrap(caps.features["chat"])
        XCTAssertEqual(chat.state, .on)
        XCTAssertEqual(chat.state(ofChild: "attachments"), .off)
        XCTAssertEqual(chat.state(ofChild: "run_status"), .unsupported)
        XCTAssertEqual(chat.state(ofChild: "never_reported"), .unsupported)
        let off = FeatureCapability(state: .off, children: ["attachments": .init(state: .on)])
        XCTAssertEqual(off.state(ofChild: "attachments"), .off, "no child is usable while the group is not on")
    }

    func testUnknownChildStateFailsClosed() throws {
        let caps = try decode(WorkspaceCapabilities.self, "fixtures/http/capabilities-reject-unknown-child-state.json")
        let state = try XCTUnwrap(caps.features["chat"]).state(ofChild: "attachments")
        XCTAssertFalse(state.isUsable)
    }

    func testChatErrorCarriesRetryAfter() throws {
        let frame = SSEFrame(event: "chat.error", data: #"{"code":"rate_limited","recovery_action":"wait_and_retry","retry_after_seconds":30}"#)
        guard case .error(let failure) = ChatStreamEvent(frame: frame) else { return XCTFail("not an error") }
        XCTAssertEqual(failure.retryAfterSeconds, 30)
        XCTAssertFalse(failure.turnAccepted)
    }
}
