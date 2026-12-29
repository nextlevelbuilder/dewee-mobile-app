import DeweeCore
import DeweeTestSupport
import XCTest

final class SetupActionsTests: XCTestCase {
    private func data(_ path: String) throws -> Data {
        try ConformanceFixtures.data("fixtures/\(path).json")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
        try JSONDecoder().decode(type, from: data(path))
    }

    /// The `body` of a mirrored upstream golden file.
    private func upstream<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data("upstream/\(name)")) as? [String: Any])
        return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: XCTUnwrap(file["body"])))
    }

    private func card(_ kind: String, _ payload: String, status: String = "pending") throws -> SetupAction {
        try JSONDecoder().decode(SetupAction.self, from: Data("""
            {"schema":"dewee.ui-action.v1","id":"a","kind":"\(kind)","status":"\(status)","title":"T","payload":\(payload),\
            "created_at":"2026-12-23T01:00:00Z","expires_at":"2026-12-23T02:00:00Z","session_key":"s","attempt_count":0}
            """.utf8))
    }

    func testAnOpenQuestionIsReadWithItsOptions() throws {
        let list = try upstream(SetupActionList.self, "actions-list-ok")
        let card = try XCTUnwrap(list.actions.first)
        XCTAssertFalse(list.truncated)
        guard case .choice(let choice)? = card.ask else { return XCTFail("not a question") }
        XCTAssertEqual(choice.options.map(\.label), ["Friendly", "Formal"])
        XCTAssertFalse(choice.allowsMany)
        XCTAssertTrue(card.isOpen(at: Date(timeIntervalSince1970: 0)))
        XCTAssertFalse(card.isOpen(at: Date(timeIntervalSince1970: 4_000_000_000)))
        XCTAssertEqual(card.shownStatus(at: Date(timeIntervalSince1970: 4_000_000_000)), .expired)
    }

    func testTheListFailsClosed() throws {
        XCTAssertThrowsError(try decode(SetupActionList.self, "http/actions-list-reject-missing-session-key"))
        XCTAssertThrowsError(try decode(SetupActionList.self, "http/actions-list-reject-wrong-schema"))
        let unknown = try XCTUnwrap(decode(SetupActionList.self, "http/actions-list-unknown-values").actions.first)
        XCTAssertEqual(unknown.kind, .unknown)
        XCTAssertEqual(unknown.status, .unknown)
        XCTAssertNil(unknown.ask)
        XCTAssertFalse(unknown.isOpen(at: Date(timeIntervalSince1970: 0)))
        let owed = try decode(SetupActionList.self, "http/actions-list-continuation-owed")
        XCTAssertTrue(owed.truncated)
        XCTAssertEqual(owed.actions.first?.continuationOwed, true)
        XCTAssertEqual(owed.actions.first?.answer?.picked, ["Tiếng Việt"])
    }

    func testAnswersAreWrittenInEachKindsShapeAndNeverCarryASecret() throws {
        func written(_ response: SetupResponse) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? NSDictionary)
        }
        let file = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data("upstream/actions-respond-request")) as? [String: Any])
        XCTAssertEqual(try written(.choice(selected: ["friendly"], freeText: nil)), file["body"] as? NSDictionary)
        XCTAssertEqual(try written(.command(confirm: false)), ["response": ["decision": "cancel"]])
        XCTAssertEqual(try written(.connectionTest), ["response": [String: String]()])
        XCTAssertEqual(try written(.upload(files: ["ref"])), ["response": ["files": ["ref"]]])
    }

    func testAStoredAnswerNamesTheTurnThatHandsItOver() throws {
        let result = try upstream(SetupRespondResult.self, "actions-respond-replayed")
        XCTAssertTrue(result.replayed)
        XCTAssertEqual(result.action.status, .resolved)
        let next = try XCTUnwrap(result.continuation)
        let request = ChatTurnRequest(continuing: next.actionID, sessionKey: next.sessionKey, agentKey: next.agentKey)
        XCTAssertTrue(request.isSendable)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? NSDictionary)
        XCTAssertEqual(Set(written.allKeys as? [String] ?? []), ["session_key", "agent_key", "setup_action_id"])
        let golden = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data("http/chat-stream-request-continuation")) as? NSDictionary)
        XCTAssertEqual(Set(written.allKeys as? [String] ?? []), Set(golden.allKeys as? [String] ?? []))
    }

    func testConflictFixturesHoldTheCardAsItStands() throws {
        struct Conflict: Decodable { let action: SetupAction }
        XCTAssertEqual(try upstream(Conflict.self, "actions-respond-closed").action.status, .expired)
        let secret = try upstream(Conflict.self, "actions-respond-console-required").action
        XCTAssertEqual(secret.kind, .secretRequest)
        XCTAssertNil(secret.ask)
    }

    func testAShapeWithAnythingUnknownIsReadOnly() throws {
        XCTAssertNil(try card("choice_request", #"{"options":[{"id":"a","label":"A"}],"extra":1}"#).ask)
        XCTAssertNil(try card("choice_request", #"{"options":[]}"#).ask)
        XCTAssertNil(try card("command_preview", #"{"command":["a",1]}"#).ask)
        XCTAssertNil(try card("upload_request", #"{"max_bytes":0}"#).ask)
        XCTAssertNil(try card("pairing_request", "{}").ask)
    }

    func testACommandShowsWhatCannotBeSeenAndABlockedOneIsNotConfirmed() throws {
        guard case .command(let command)? = try card(
            "command_preview", #"{"command":["rm","a b","x\u202ey"],"policy_outcome":"blocked"}"#).ask
        else { return XCTFail("not a command") }
        XCTAssertEqual(command.line, #"rm 'a b' $'x\u202ey'"#)
        XCTAssertFalse(command.mayConfirm)
        guard case .command(let cut)? = try card("command_preview", #"{"command":["a...[truncated]"]}"#).ask
        else { return XCTFail("not a command") }
        XCTAssertFalse(cut.mayConfirm)
    }

    func testAnUploadCardTakesOnlyItsKinds() throws {
        guard case .upload(let upload)? = try card(
            "upload_request", #"{"accept":[".csv","image/*"],"max_bytes":99999999999}"#).ask
        else { return XCTFail("not an upload") }
        XCTAssertTrue(upload.accepts(fileName: "A.CSV", mimeType: "text/plain"))
        XCTAssertTrue(upload.accepts(fileName: "p", mimeType: "image/png"))
        XCTAssertFalse(upload.accepts(fileName: "p.pdf", mimeType: "application/pdf"))
        XCTAssertEqual(upload.byteLimit, ChatFileSafety.maxUploadBytes)
    }

    func testHowARunEndedIsAdvisory() throws {
        func status(_ path: String) throws -> ChatSessionStatus { try decode(ChatSessionStatus.self, "http/\(path)") }
        XCTAssertEqual(try status("session-status-last-run-completed").lastRun?.outcome, .completed)
        XCTAssertEqual(try status("session-status-last-run-unknown-recovery").lastRun?.recoveryAction, "synthetic_future_action")
        XCTAssertNil(try status("session-status-last-run-without-run-id").lastRun)
        XCTAssertEqual(try upstream(ChatSessionStatus.self, "session-status-last-run-failed").lastRun?.recoveryCode, "provider_timeout")
        XCTAssertEqual(try upstream(ChatSessionStatus.self, "session-status-last-run-cancelled").lastRun?.outcome, .cancelled)
        let unknown = try upstream(ChatSessionStatus.self, "session-status-reject-unknown-outcome")
        XCTAssertNil(unknown.lastRun)
        XCTAssertFalse(unknown.running)
    }

    func testConflictReasonsAreRead() throws {
        for (name, reason) in [
            ("action-closed", "action_closed"), ("continuation-in-progress", "continuation_in_progress"),
            ("conflict-unknown-reason", "synthetic_future_reason"),
        ] {
            XCTAssertEqual(try decode(RelayErrorEnvelope.self, "http/error-chat-\(name)").error.reason, reason)
        }
        XCTAssertNil(try decode(RelayErrorEnvelope.self, "http/error-chat-conflict-without-reason").error.reason)
        XCTAssertEqual(try decode(RelayErrorEnvelope.self, "http/error-chat-run-in-progress").error.code, "run_in_progress")
        XCTAssertEqual(try upstream(RelayErrorEnvelope.self, "error-hand-over-already-sent").error.reason, "continuation_sent")
    }

    func testAStreamedCardIsOnlyASignToReadTheList() {
        let frame = SSEFrame(event: "tool.call.completed", data: #"{"ui_action":{"kind":"choice_request"}}"#)
        XCTAssertEqual(ChatStreamEvent(frame: frame), .setupCard)
        XCTAssertEqual(
            ChatStreamEvent(frame: SSEFrame(event: "tool.call.completed", data: "{}")), .unknown(name: "tool.call.completed"))
    }
}
