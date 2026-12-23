@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

final class ChatRunStatusTests: ChatRuleTestCase {
    private func status(_ json: String, status: Int = 200) { transport.reply("/status", status: status, json: json) }
    private var asked: Int { transport.requests(to: "/status").count }
    private static let unavailable = #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#

    func testAnAnswerStartedElsewhereIsShownUntilHistoryHasIt() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":true,"run_id":"run_x"}"#)
        let chat = try await openChat(store)
        try await until("following") { chat.phase == .following }
        XCTAssertTrue(chat.isRunning)
        chat.draft = "Wait for it"
        XCTAssertFalse(chat.canSend, "the chat is busy")

        status(#"{"running":false}"#)
        transport.reply("chat/history", json: Self.history([("m0", "user", "Elsewhere"), ("m1", "assistant", "Done.")]))
        clock.tick()
        try await until("the answer") { chat.phase == .idle && chat.transcript.messages.count == 2 }
        XCTAssertEqual(transport.openedStreams, 0, "nothing was sent")
        XCTAssertEqual(chat.draft, "Wait for it")
        XCTAssertTrue(chat.canSend)
    }

    func testWaitsGrowToThirtySecondsAndFollowTheServersWait() async throws {
        let store = try await chatStore(runStatus: true)
        for _ in 0..<4 { status(#"{"running":true,"run_id":"run_x"}"#) }
        status(Self.unavailable, status: 503)
        let chat = try await openChat(store)
        for count in 1...5 {
            try await until("wait \(count)") { self.clock.waits.count == count }
            if count < 5 { clock.tick() }
        }
        XCTAssertEqual(clock.waits, [5, 10, 20, 30, 30])
        XCTAssertEqual(chat.phase, .following, "a failed read never clears a run")
        XCTAssertNil(chat.failure, "and is not shown as a problem of the chat")
        XCTAssertEqual(ChatRunAnswer(RelayError.server(status: 429, code: "rate_limited", message: "", retryAfterSeconds: 60, requestID: "r")), .unknown(retryAfter: 60))
        var backoff = ChatRunBackoff()
        XCTAssertEqual(backoff.delay(retryAfter: 60), 60)
        chat.leave()
    }

    func testAFailedFirstReadIsAskedAgainWithoutClaimingARun() async throws {
        let store = try await chatStore(runStatus: true)
        status(Self.unavailable, status: 503)
        let chat = try await openChat(store)
        try await until("a wait") { self.clock.waits == [5] }
        XCTAssertEqual(chat.phase, .idle)
        status(#"{"running":true}"#)
        clock.tick()
        try await until("following") { chat.phase == .following }
        chat.leave()
    }

    func testARefusedStatusIsNotAskedAgainUntilReopened() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"error":{"code":"not_found","message":"Synthetic."}}"#, status: 404)
        let chat = try await openChat(store)
        try await until("asked") { self.asked == 1 }
        try await settle()
        XCTAssertEqual(chat.phase, .idle)
        XCTAssertTrue(clock.waits.isEmpty)
        chat.followRunIfAny()
        try await settle()
        XCTAssertEqual(asked, 1)
        chat.leave()
        status(#"{"running":false}"#)
        await chat.open()
        try await until("asked anew") { self.asked == 2 }
    }

    func testAServerThatCannotSayIsNeverAsked() async throws {
        let store = try await chatStore(runStatus: false)
        _ = try await openChat(store)
        try await settle()
        XCTAssertEqual(asked, 0)
    }

    func testLeavingEndsTheQuestions() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":true}"#)
        let chat = try await openChat(store)
        try await until("following") { chat.phase == .following && self.clock.waits.count == 1 }
        chat.leave()
        XCTAssertEqual(chat.phase, .idle)
        clock.tick()
        try await settle()
        XCTAssertEqual(asked, 1)
    }

    func testStoppingAFollowedRunNamesItAndAsksAtOnce() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":true,"run_id":"run_x"}"#)
        let chat = try await openChat(store)
        try await until("following") { chat.phase == .following && self.clock.waits.count == 1 }
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        status(#"{"running":false}"#)
        chat.stop()
        try await until("ended") { chat.phase == .idle && self.asked == 2 }
        let abort = try body(XCTUnwrap(transport.requests(to: "chat/abort").first))
        XCTAssertEqual(abort["run_id"] as? String, "run_x")
        XCTAssertNil(chat.failure)
    }

    func testACutReplyThatStillRunsIsFollowedAndDecidedWhenItEnds() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await openChat(store)
        try await until("asked") { self.asked == 1 }
        status(#"{"running":true,"run_id":"run_a"}"#)
        chat.draft = "Long job"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        transport.finish(0)
        try await until("still answering") { chat.phase == .following }
        XCTAssertNil(chat.failure)
        XCTAssertFalse(chat.canSend, "the first message cannot be sent again meanwhile")

        status(#"{"running":false}"#)
        transport.reply("chat/history", json: Self.history([("m0", "user", "Long job"), ("m1", "assistant", "Finished.")]))
        try await until("a wait") { !self.clock.waits.isEmpty }
        clock.tick()
        try await until("decided") { chat.phase == .idle && chat.transcript.messages.last?.id == "m1" }
        XCTAssertEqual(chat.draft, "", "it landed, so it is not offered again")
        XCTAssertEqual(transport.openedStreams, 1)
    }

    func testAnUnreadableStatusKeepsTheDecisionPending() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await openChat(store)
        try await until("asked") { self.asked == 1 }
        chat.draft = "Maybe"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        status(Self.unavailable, status: 503)
        let reads = transport.requests(to: "chat/history").count
        transport.finish(0)
        try await until("pending") { self.asked == 2 && chat.failure?.recovery == .reconcile("Maybe") }
        XCTAssertEqual(transport.requests(to: "chat/history").count, reads, "a run may still be going: history cannot decide yet")
        XCTAssertEqual(chat.draft, "")
    }

    func testComingBackDecidesAPendingTurnWithoutSending() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        chat.draft = "Sent before the app was suspended"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        transport.finish(0)
        try await until("unknown") { chat.failure?.kind == .unknownOutcome }

        transport.reply("chat/history", json: Self.history([("m0", "user", "Sent before the app was suspended")]))
        await store.refresh()
        try await until("decided") { chat.failure == nil && chat.transcript.messages.map(\.id) == ["m0"] }
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(transport.openedStreams, 1)
    }

    func testAStreamFoundCutAfterComingBackIsLookedUpByItself() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        chat.draft = "Cut while away"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        chat.catchUp()
        XCTAssertEqual(chat.phase, .streaming, "a stream that still works goes on")
        transport.reply("chat/history", json: Self.empty)
        transport.finish(0)
        try await until("handed back") { chat.draft == "Cut while away" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(transport.openedStreams, 1, "the person sends it again, not the app")
    }

    func testASecondMessageRefusedByARunningReplyWaitsInTheComposer() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        transport.failNextStream(RelayError.server(status: 409, code: "run_in_progress", message: "", retryAfterSeconds: nil, requestID: "req-409"))
        chat.draft = "Too early"
        chat.send()
        try await until("refused") { chat.failure != nil }
        XCTAssertEqual(chat.failure, ChatFailure(kind: .replyInProgress, recovery: .none, requestID: "req-409"))
        XCTAssertEqual(chat.draft, "Too early")
        XCTAssertTrue(chat.transcript.messages.isEmpty)
    }

    func testClosingTheWorkspaceDropsLateAnswers() async throws {
        let store = try await chatStore(runStatus: true)
        transport.hold("/status")
        status(#"{"running":true}"#)
        let chat = try await openChat(store)
        try await until("held") { self.transport.heldCount == 1 }
        store.close()
        transport.release()
        try await settle()
        XCTAssertEqual(chat.phase, .idle)
        XCTAssertTrue(clock.waits.isEmpty)
    }
}

final class ChatHistoryPagingTests: XCTestCase {
    private func page(_ cursor: String, _ next: String) throws -> ChatHistoryPage {
        try JSONDecoder().decode(ChatHistoryPage.self, from: Data(
            #"{"session_key":"s","cursor":"\#(cursor)","next_cursor":"\#(next)","reset":false,"messages":[]}"#.utf8))
    }

    func testCursorsAreSentBackAsReceived() throws {
        var paging = ChatHistoryPaging()
        XCTAssertNil(paging.cursor)
        XCTAssertTrue(paging.advance(past: try page("", "opaque+/=Ω")))
        XCTAssertEqual(paging.cursor, "opaque+/=Ω")
        XCTAssertTrue(paging.advance(past: try page("opaque+/=Ω", "7")), "a number is no more than text")
        XCTAssertFalse(paging.advance(past: try page("7", "7")))
    }

    func testAnswersThatGoBackOrNameNothingEndTheRead() throws {
        var paging = ChatHistoryPaging(from: "a")
        XCTAssertTrue(paging.advance(past: try page("a", "b")))
        XCTAssertFalse(paging.advance(past: try page("b", "a")), "already asked for")
        XCTAssertFalse(paging.advance(past: try page("b", "")))
    }
}
