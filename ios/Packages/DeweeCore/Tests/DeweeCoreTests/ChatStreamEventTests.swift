import DeweeCore
import XCTest

final class ChatStreamEventTests: XCTestCase {
    func testKnownEventsDecodeFromSnakeCaseFrames() {
        XCTAssertEqual(
            ChatStreamEvent(frame: SSEFrame(event: "chat.started", data: #"{"run_id":"r1","session_key":"s1"}"#)),
            .started(runID: "r1", sessionKey: "s1")
        )
        XCTAssertEqual(ChatStreamEvent(frame: SSEFrame(event: "message.delta", data: #"{"delta":"Xin chào"}"#)), .messageDelta("Xin chào"))
        XCTAssertEqual(ChatStreamEvent(frame: SSEFrame(event: "chat.stopped", data: "{}")), .stopped)
        XCTAssertEqual(
            ChatStreamEvent(frame: SSEFrame(event: "message.completed", data: #"{"message":{"role":"assistant","content":"Xong","created_at":"x"},"usage":{}}"#)),
            .messageCompleted(content: "Xong")
        )
        let failure = ChatStreamEvent(frame: SSEFrame(event: "chat.error", data: #"{"code":"runtime_unavailable","recovery_action":"retry","turn_accepted":true}"#))
        XCTAssertEqual(failure, .error(.init(code: "runtime_unavailable", message: nil, recoveryAction: "retry", turnAccepted: true)))
        XCTAssertTrue(failure.isTerminal)
    }

    func testUnknownEventIsKeptAndNotTerminal() {
        let event = ChatStreamEvent(frame: SSEFrame(event: "reasoning.galaxy", data: "{}"))
        XCTAssertEqual(event, .unknown(name: "reasoning.galaxy"))
        XCTAssertFalse(event.isTerminal)
    }

    func testKnownEventWithBadPayloadIsMalformedNotGuessed() {
        XCTAssertEqual(ChatStreamEvent(frame: SSEFrame(event: "message.delta", data: "not json")), .malformed(name: "message.delta"))
        XCTAssertEqual(ChatStreamEvent(frame: SSEFrame(event: "message.completed", data: "{}")), .malformed(name: "message.completed"))
    }
}
