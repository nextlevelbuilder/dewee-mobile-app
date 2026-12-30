@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

final class ChatSetupCardsTests: ChatRuleTestCase {
    private static let cardID = "00000000-0000-4000-8000-0000000000a1"

    private var lists: Int { transport.requests(to: "/actions").count }

    private func card(
        kind: String = "choice_request", status: String = "pending", owed: Bool = false, result: String? = nil,
        payload: String = #"{"options":[{"id":"friendly","label":"Friendly"},{"id":"formal","label":"Formal"}]}"#
    ) -> String {
        """
        {"schema":"dewee.ui-action.v1","id":"\(Self.cardID)","kind":"\(kind)","status":"\(status)","title":"Which tone?",\
        "payload":\(payload),"created_at":"2026-12-23T01:00:00Z","expires_at":"2099-12-23T02:00:00Z",\
        "session_key":"\(sessionKey)","attempt_count":0\(owed ? #","continuation_owed":true"# : "")\
        \(result.map { #","result":\#($0)"# } ?? "")}
        """
    }

    private func list(_ cards: String...) { transport.reply("/actions", json: #"{"actions":[\#(cards.joined(separator: ","))]}"#) }

    private func answered(status: Int = 200) {
        transport.reply("/respond", status: status, json: """
            {"action":\(card(status: "resolved", result: #"{"selected":["friendly"]}"#)),"replayed":false,\
            "continuation":{"session_key":"\(sessionKey)","agent_key":"helper","setup_action_id":"\(Self.cardID)"}}
            """)
    }

    private func openCards(
        _ cards: String, runStatus: Bool = false, actions: CapabilityState = .on, role: WorkspaceRole = .owner
    ) async throws -> ChatConversation {
        let base = try XCTUnwrap(URL(string: "https://relay.staging.example.invalid/api/client/v1"))
        let client = RelayClient(
            configuration: try RelayConfiguration(baseURL: base, clientID: "dewee-ios"), transport: transport)
        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        transport.reply("/meta", json: """
            {"contract_version":"2026-12-28","sign_in":{"authorize_path":"/a"},"console_origin":"https://console.synthetic.example",\
            "supports":{"session_run_status":\(runStatus),"session_last_run":true,"setup_actions":true}}
            """)
        let asked = transport.requests(to: "/meta").count
        let store = ChatStore(
            context: WorkspaceContext(
                workspaceID: "ws_synthetic_0001", userID: "usr_synthetic_0001", role: role,
                capabilities: WorkspaceCapabilities(
                    contractVersion: "1", features: ["chat": .init(state: .on), "actions": .init(state: actions)]),
                relay: client, tokens: ChatTestTokens(), isCurrent: { true }),
            client: client, drafts: drafts, consent: consent,
            now: { [clock] in clock.now }, sleep: { [clock] in try await clock.sleep($0) })
        await store.load()
        try await until("the offers") { self.transport.requests(to: "/meta").count == asked + 1 }
        try await settle()
        list(cards)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.empty)
        await chat.open()
        self.store = store
        return chat
    }

    private var store: ChatStore?

    func testAnAnswerIsSentOnceAndHandedToTheAgentWithoutAMessage() async throws {
        let chat = try await openCards(card())
        XCTAssertEqual(chat.setup.cards.map(\.id), [Self.cardID])
        XCTAssertTrue(chat.setup.offersAnswer(chat.setup.cards[0]))

        answered()
        await chat.setup.answer(Self.cardID, with: .choice(selected: ["friendly"], freeText: nil))
        try await until("the turn") { self.transport.openedStreams == 1 }
        let sent = try body(XCTUnwrap(transport.requests(to: "/respond").first))
        XCTAssertEqual((sent["response"] as? [String: Any])?["selected"] as? [String], ["friendly"])
        let turn = try body(XCTUnwrap(transport.requests(to: "chat/stream").first))
        XCTAssertEqual(Set(turn.keys), ["session_key", "agent_key", "setup_action_id"])
        XCTAssertEqual(turn["agent_key"] as? String, "helper")

        list(card(status: "resolved", result: #"{"selected":["friendly"]}"#))
        transport.reply("chat/history", json: Self.history([("m1", "assistant", "Friendly it is.")]))
        transport.feed(0, Self.frame("message.completed", #"{"message":{"content":"Friendly it is."}}"#))
        try await until("replied") { chat.phase == .idle && chat.transcript.messages.last?.id == "m1" }
        XCTAssertEqual(chat.transcript.messages.count, 1, "no message of the person was made up")
        XCTAssertNil(chat.setup.handOver(of: chat.setup.cards[0]))
        XCTAssertEqual(chat.setup.cards[0].answer?.picked, ["Friendly"])
    }

    func testAConsoleOnlyRefusalLinksOnlyToTheTrustedConsole() async throws {
        let chat = try await openCards(card())
        transport.reply("/respond", status: 409, json: """
            {"error":{"code":"console_required","message":"x","details":{"kind":"secret_request","console_url":"https://evil.example/x"}}}
            """)
        await chat.setup.answer(Self.cardID, with: .choice(selected: ["friendly"], freeText: nil))
        guard case .console(let url)? = chat.setup.answers[Self.cardID] else { return XCTFail("no console state") }
        XCTAssertEqual(url?.host, "console.synthetic.example")
        XCTAssertEqual(transport.openedStreams, 0)
    }

    func testAnUnknownOutcomeReadsTheCardAgainAndSendsNothingMore() async throws {
        let chat = try await openCards(card())
        transport.reply("/respond", status: 503, json: #"{"error":{"code":"decision_outcome_unknown","message":"x"}}"#)
        list(card())
        await chat.setup.answer(Self.cardID, with: .choice(selected: ["friendly"], freeText: nil))
        XCTAssertEqual(chat.setup.answers[Self.cardID], .unconfirmed)
        XCTAssertEqual(transport.requests(to: "/respond").count, 1)
        XCTAssertEqual(lists, 2)
    }

    func testAnUnreadCardAfterAnUnknownOutcomeMustBeCheckedFirst() async throws {
        let chat = try await openCards(card())
        transport.reply("/respond", status: 502, json: #"{"error":{"code":"runtime_unavailable","message":"x"}}"#)
        await chat.setup.answer(Self.cardID, with: .choice(selected: ["friendly"], freeText: nil))
        XCTAssertEqual(chat.setup.answers[Self.cardID], .unverified)
        await chat.setup.answer(Self.cardID, with: .choice(selected: ["formal"], freeText: nil))
        XCTAssertEqual(transport.requests(to: "/respond").count, 1)
        list(card(status: "resolved", owed: true, result: #"{"selected":["friendly"]}"#))
        await chat.setup.check(Self.cardID)
        XCTAssertNil(chat.setup.answers[Self.cardID])
        XCTAssertEqual(chat.setup.handOver(of: chat.setup.cards[0]), .offered)
        XCTAssertEqual(transport.openedStreams, 0, "offered, never sent on its own")
    }

    private func refuseHandOver(_ reason: String) {
        transport.refuseNextStream(
            status: 409, json: #"{"error":{"code":"conflict","message":"x","details":{"reason":"\#(reason)"}}}"#)
    }

    func testAnAnswerTheAgentAlreadyHasIsNotOfferedAgain() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        refuseHandOver("continuation_sent")
        chat.setup.tellAgent(Self.cardID)
        try await until("settled") { chat.phase == .idle && chat.setup.listed.first?.continuationOwed == false }
        XCTAssertNil(chat.failure)
        XCTAssertTrue(chat.transcript.messages.isEmpty)
    }

    func testAClosedHandOverIsListedAgainAndOfferedOnlyWhenOwed() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        refuseHandOver("action_closed")
        list(card(status: "resolved"))
        list(card(status: "resolved"))
        chat.setup.tellAgent(Self.cardID)
        try await until("read again") { self.lists >= 2 && chat.setup.listed.first?.continuationOwed == false }
        XCTAssertNil(chat.setup.listed.first.flatMap { chat.setup.handOver(of: $0) })
    }

    func testAHandOverRefusedForARunningReplyWaitsAndGoesAfterIt() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        transport.refuseNextStream(status: 409, json: #"{"error":{"code":"run_in_progress","message":"x"}}"#)
        chat.setup.tellAgent(Self.cardID)
        try await until("waiting") { chat.phase == .idle && chat.setup.listed.first.flatMap { chat.setup.handOver(of: $0) } == .queued }
        XCTAssertEqual(transport.openedStreams, 0)
        list(card(status: "resolved", owed: true))
        await chat.setup.turnEnded()
        try await until("sent") { self.transport.openedStreams == 1 }
    }

    func testStoppingBeforeTheStreamOpensOffersTheAnswerAgain() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        list(card(status: "resolved", owed: true))
        list(card(status: "resolved", owed: true))
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        chat.setup.tellAgent(Self.cardID)
        // The turn's task has not run yet, so no stream is open.
        chat.stop()
        try await until("offered again") {
            chat.phase == .idle && chat.setup.listed.first.flatMap { chat.setup.handOver(of: $0) } == .offered
        }
        list(card(status: "resolved", owed: true))
        chat.setup.tellAgent(Self.cardID)
        XCTAssertEqual(chat.setup.handOver(of: chat.setup.cards[0]), .sending)
    }

    func testAnAnswerBlockedByTheAIQuestionIsOfferedAndGoesOnceAllowed() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        consent.setAllowed(false, workspaceID: "ws_synthetic_0001")
        chat.setup.tellAgent(Self.cardID)
        XCTAssertEqual(chat.setup.handOver(of: chat.setup.cards[0]), .offered)
        XCTAssertEqual(transport.openedStreams, 0)
        chat.allowAI()
        chat.setup.tellAgent(Self.cardID)
        try await until("sent") { self.transport.openedStreams == 1 }
    }

    func testClosingAFailureSendsTheAnswerThatWaitedForIt() async throws {
        let chat = try await openCards(card(status: "resolved", owed: true))
        transport.failNextStream(URLError(.networkConnectionLost))
        chat.draft = "hello"
        chat.send()
        try await until("failed") { chat.phase == .idle && chat.failure?.canRetry == true }
        try await settle()
        chat.setup.tellAgent(Self.cardID)
        XCTAssertEqual(chat.setup.handOver(of: chat.setup.cards[0]), .queued)
        chat.dismissFailure()
        try await until("sent") { self.transport.openedStreams == 1 }
    }

    func testAMemberIsOfferedOnlyQuestions() async throws {
        let chat = try await openCards(card(kind: "command_preview", payload: #"{"command":["ls"]}"#), role: .member)
        XCTAssertFalse(chat.setup.offersAnswer(chat.setup.cards[0]))
        XCTAssertTrue(chat.setup.isForOwnerOnly(chat.setup.cards[0]))
    }

    func testWithoutThePermissionNothingIsRead() async throws {
        let chat = try await openCards(card(), actions: .scopeRequired)
        XCTAssertEqual(chat.setup.access, .signInAgain)
        XCTAssertEqual(lists, 0)
    }

    func testAFollowedRunEndsAsTheServerSaysAndIsOtherwiseUnknown() async throws {
        for (answer, expected) in [
            (#"{"running":false,"run_id":null,"last_run":{"run_id":"run_x","outcome":"failed","recovery_code":"c","recovery_action":"retry","ended_at":"2026-12-28T01:00:00Z"}}"#,
             ChatRunEnding.failed(recoveryAction: "retry")),
            (#"{"running":false,"run_id":null,"last_run":{"run_id":"other","outcome":"completed","ended_at":"2026-12-28T01:00:00Z"}}"#,
             ChatRunEnding.unknown),
            (#"{"running":false,"run_id":null}"#, ChatRunEnding.unknown),
        ] {
            transport.reply("/status", json: #"{"running":true,"run_id":"run_x"}"#)
            let chat = try await openCards(card(), runStatus: true)
            try await until("following") { chat.phase == .following && !self.clock.waits.isEmpty }
            transport.reply("/status", json: answer)
            try await until("ended") { self.clock.tick(); return chat.phase == .idle }
            XCTAssertEqual(chat.runEnding, expected)
            chat.leave()
        }
    }
}
