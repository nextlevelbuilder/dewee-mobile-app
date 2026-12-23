@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

/// Asking again to stop a reply names the reply the person stopped, and no other.
final class ChatStopAgainTests: ChatRuleTestCase {
    private func status(_ json: String) { transport.reply("/status", json: json) }
    private func abortedRuns() throws -> [String?] {
        try transport.requests(to: "chat/abort").map { try body($0)["run_id"] as? String }
    }

    /// A chat replying as `run_1`.
    private func replyingChat(_ store: ChatStore) async throws -> ChatConversation {
        let chat = try await openChat(store)
        chat.draft = "Long"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_1","session_key":"\#(chat.sessionKey!)","agent_key":"super-agent"}"#))
        transport.feed(0, Self.frame("message.delta", #"{"delta":"Part"}"#))
        try await until("the first words") { chat.transcript.messages.last?.content == "Part" }
        return chat
    }

    private func failAbort() { transport.reply("chat/abort", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#) }

    func testStoppingAgainNamesTheSameRun() async throws {
        let store = try await chatStore()
        let chat = try await replyingChat(store)
        failAbort()
        chat.stop()
        try await until("unconfirmed") { chat.failure?.kind == .stopUnconfirmed }
        failAbort()
        chat.retry()
        try await until("unconfirmed again") { self.transport.requests(to: "chat/abort").count == 2 && chat.failure != nil }
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        chat.retry()
        try await until("stopped") { chat.phase == .idle && self.transport.requests(to: "chat/abort").count == 3 }
        XCTAssertEqual(try abortedRuns(), ["run_1", "run_1", "run_1"])
    }

    func testStoppingAgainNeverNamesANewerRun() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await replyingChat(store)
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        failAbort()
        status(#"{"running":true,"run_id":"run_1"}"#)
        chat.stop()
        try await until("still shown") { chat.phase == .following && self.clock.waits.count == 1 }
        XCTAssertEqual(chat.failure?.recovery, .stopAgain)

        status(#"{"running":true,"run_id":"run_2"}"#)
        clock.tick()
        try await until("the newer reply") { self.clock.waits.count == 2 }
        XCTAssertNil(chat.failure, "the reply that was to be stopped is over")
        chat.retry()
        try await settle()
        XCTAssertEqual(try abortedRuns(), ["run_1"])
        XCTAssertEqual(chat.phase, .following, "the newer reply goes on")
        chat.leave()
    }

    func testAStatusWithoutARunIDDoesNotLoseTheKnownOne() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await replyingChat(store)
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        status(#"{"running":true}"#)
        transport.finish(0)
        try await until("following") { chat.phase == .following && self.clock.waits.count == 1 }
        failAbort()
        status(#"{"running":true}"#)
        chat.stop()
        try await until("unconfirmed") { chat.failure?.recovery == .stopAgain && self.clock.waits.count == 2 }
        failAbort()
        status(#"{"running":true}"#)
        chat.retry()
        try await until("asked again") { self.transport.requests(to: "chat/abort").count == 2 }
        XCTAssertEqual(try abortedRuns(), ["run_1", "run_1"])
        chat.leave()
    }

    /// A reply stopped before the server named it, with the stop unconfirmed while the status said `answer`.
    private func stopUnnamed(_ store: ChatStore, then answer: String) async throws -> ChatConversation {
        status(#"{"running":false}"#)
        let chat = try await openChat(store)
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        chat.draft = "Long"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        failAbort()
        status(answer)
        chat.stop()
        try await until("asked after the stop") { self.clock.waits.count == 1 }
        return chat
    }

    func testARunNamedAfterAnUnnamedStopIsNotTakenForTheStoppedOne() async throws {
        let store = try await chatStore(runStatus: true)
        let chat = try await stopUnnamed(store, then: #"{"running":true,"run_id":"run_2"}"#)
        XCTAssertNil(chat.failure, "nothing proves that this is the reply that was to be stopped")
        XCTAssertEqual(chat.phase, .following, "it is shown, with its own Stop")
        chat.retry()
        try await settle()
        XCTAssertEqual(try abortedRuns(), [])

        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        status(#"{"running":false}"#)
        chat.stop()
        try await until("stopped") { chat.phase == .idle }
        XCTAssertEqual(try abortedRuns(), ["run_2"], "stopping the shown reply is the person's own choice")
        chat.leave()
    }

    func testStoppingAnUnnamedReplyAgainOnlyAsksWhatRuns() async throws {
        let store = try await chatStore(runStatus: true)
        let chat = try await stopUnnamed(store, then: #"{"running":true}"#)
        XCTAssertEqual(chat.failure?.recovery, .stopAgain)
        status(#"{"running":true,"run_id":"run_2"}"#)
        chat.retry()
        try await until("a name") { self.clock.waits.count == 2 }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.phase, .following)
        XCTAssertEqual(try abortedRuns(), [], "an abort that names no run would stop whatever runs by now")
        chat.leave()
    }

    func testStoppingAnUnnamedReplyAgainReadsTheChatWhenTheServerCannotSay() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        chat.draft = "Long"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        failAbort()
        chat.stop()
        try await until("unconfirmed") { chat.failure?.recovery == .stopAgain }
        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        chat.retry()
        try await until("handed back") { chat.draft == "Long" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(try abortedRuns(), [nil])
    }

    func testStoppingAReplyWithoutANameStopsNoOtherRun() async throws {
        let store = try await chatStore(runStatus: true)
        let chat = try await stopUnnamed(store, then: #"{"running":true,"run_id":"run_elsewhere"}"#)
        XCTAssertEqual(try abortedRuns(), [], "the chat may be answering another device")
        XCTAssertEqual(chat.phase, .following)
        XCTAssertEqual(drafts.sentTurns(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: chat.sessionKey!)).map(\.text), ["Long"])
        chat.leave()
    }

    func testAMessageIsDecidedOnceTheReplyThatCouldNotBeStoppedEnded() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await replyingChat(store)
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        failAbort()
        for _ in 0..<2 { status(#"{"running":false}"#) }
        for _ in 0..<2 { transport.reply("chat/history", json: Self.history([("m0", "user", "Another")])) }
        chat.stop()
        try await until("handed back") { chat.draft == "Long" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(try abortedRuns(), ["run_1"])
        chat.leave()
    }

    func testStoppingAReplyWithoutANameSaysSoWhenTheServerDoesNotAnswer() async throws {
        let store = try await chatStore(runStatus: true)
        status(#"{"running":false}"#)
        let chat = try await openChat(store)
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        chat.draft = "Long"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        for _ in 0..<2 {
            transport.reply("/status", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        }
        chat.stop()
        try await until("unconfirmed") { chat.failure?.kind == .stopUnconfirmed && self.clock.waits.count == 1 }
        let asked = transport.requests(to: "/status").compactMap { $0.value(forHTTPHeaderField: "X-Request-Id") }
        XCTAssertTrue(asked.contains(try XCTUnwrap(chat.failure?.requestID)), "the failed read can be quoted")
        XCTAssertEqual(chat.draft, "", "nobody knows yet whether the chat has the message")

        for _ in 0..<2 { status(#"{"running":false}"#) }
        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        clock.tick()
        try await until("handed back") { chat.draft == "Long" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(try abortedRuns(), [])
        chat.leave()
    }
}
