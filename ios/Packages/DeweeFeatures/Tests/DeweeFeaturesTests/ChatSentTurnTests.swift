@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

/// A message that left the composer survives the end of the app and a workspace switch until its
/// outcome is known, and is never sent again by the app.
final class ChatSentTurnTests: ChatRuleTestCase {
    private static let notConnected = RelayError.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "req-offline")
    private var slot: String { ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: listedKey) }
    private var listedKey = ""

    /// The first listed chat with `messages` stored in it.
    private func openChat(_ store: ChatStore, holding messages: [(String, String, String)]) async throws -> ChatConversation {
        let chat = store.conversation(for: store.sessions[0])
        listedKey = store.sessions[0].key
        transport.reply("chat/history", json: Self.history(messages))
        await chat.open()
        return chat
    }

    private func send(_ text: String, in chat: ChatConversation) async throws {
        let streams = transport.openedStreams
        chat.draft = text
        chat.send()
        try await until("the stream") { self.transport.openedStreams == streams + 1 }
    }

    private func sendAndDrop(_ text: String, in chat: ChatConversation) async throws {
        try await send(text, in: chat)
        transport.finish(transport.openedStreams - 1)
        try await until("the unknown outcome") { chat.failure?.recovery == .reconcile(text) }
    }

    func testAMessageThatNeverLeftIsBackInTheComposerAfterARelaunch() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-sent-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("drafts.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = try await chatStore(drafts: ChatDraftStore(fileURL: file))
        let chat = try await openChat(before, holding: [])
        transport.failNextStream(Self.notConnected)
        chat.draft = "Unsent"
        chat.send()
        try await until("offline") { chat.failure?.kind == .offline }
        chat.draft = "Next"
        before.close()

        for time in ["first", "second"] {
            let store = try await chatStore(drafts: ChatDraftStore(fileURL: file))
            let again = store.conversation(for: store.sessions[0])
            XCTAssertEqual(again.draft, "Unsent\n\nNext", "given back once, \(time) relaunch")
            store.close()
        }
        XCTAssertEqual(transport.requests(to: "chat/stream").count, 1)
    }

    func testAMessageOfUnknownOutcomeIsDecidedByHistoryAfterARelaunch() async throws {
        let stored = [("m0", "user", "Same"), ("m1", "assistant", "Answer")]
        let before = try await chatStore()
        try await send("Same", in: try await openChat(before, holding: stored))
        before.close()

        let store = try await chatStore()
        let chat = store.conversation(for: store.sessions[0])
        chat.draft = "Next"
        for _ in 0..<2 { transport.reply("chat/history", json: Self.history(stored)) }
        transport.hold("chat/history")
        let opening = Task { await chat.open() }
        try await until("the read") { self.transport.heldCount == 1 }
        XCTAssertFalse(chat.canSend)
        transport.release()
        await opening.value
        XCTAssertEqual(chat.draft, "Same\n\nNext", "an equal earlier message is not taken for it")
        XCTAssertTrue(chat.canSend)
        XCTAssertNil(chat.failure)
        XCTAssertNil(drafts.sentTurn(for: slot))
        XCTAssertEqual(transport.requests(to: "chat/stream").count, 1, "nothing is sent again by itself")
    }

    func testAMessageThatLandedIsNotOfferedAgainAfterARelaunch() async throws {
        let before = try await chatStore()
        try await sendAndDrop("Landed", in: try await openChat(before, holding: [("m0", "user", "Before")]))
        before.close()

        let store = try await chatStore()
        let chat = try await openChat(store, holding: [("m0", "user", "Before"), ("m1", "user", "Landed"), ("m2", "assistant", "Reply")])
        XCTAssertEqual(chat.draft, "")
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["Before", "Landed", "Reply"])
        XCTAssertNil(drafts.sentTurn(for: slot))
    }

    func testAnUndecidedMessageStaysVisibleAndBlocksSendingWhileTheServerCannotSay() async throws {
        let before = try await chatStore()
        try await sendAndDrop("Maybe", in: try await openChat(before, holding: []))
        before.close()

        let store = try await chatStore(runStatus: true)
        transport.reply("/status", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        let chat = try await openChat(store, holding: [("m0", "user", "Older")])
        XCTAssertEqual(chat.failure?.recovery, .reconcile("Maybe"))
        XCTAssertEqual(chat.transcript.messages.last?.content, "Maybe")
        XCTAssertEqual(chat.transcript.messages.last?.delivery, .notConfirmed)
        chat.draft = "Next"
        XCTAssertFalse(chat.canSend)
        XCTAssertNotNil(drafts.sentTurn(for: slot))

        chat.dismissFailure()
        XCTAssertTrue(chat.canSend, "the person let it go")
        XCTAssertNil(drafts.sentTurn(for: slot))
    }

    func testAReplyStillRunningAfterARelaunchDecidesWhenItEnds() async throws {
        let before = try await chatStore()
        try await send("Long job", in: try await openChat(before, holding: []))
        before.close()

        let store = try await chatStore(runStatus: true)
        transport.reply("/status", json: #"{"running":true,"run_id":"run_a"}"#)
        let chat = try await openChat(store, holding: [("m0", "user", "Older")])
        try await until("following") { chat.phase == .following && self.clock.waits.count == 1 }
        XCTAssertNotNil(drafts.sentTurn(for: slot))
        transport.reply("/status", json: #"{"running":false}"#)
        transport.reply("chat/history", json: Self.history([("m1", "user", "Long job"), ("m2", "assistant", "Done.")]))
        clock.tick()
        try await until("decided") { chat.phase == .idle && chat.transcript.messages.last?.id == "m2" }
        XCTAssertEqual(chat.draft, "")
        XCTAssertNil(drafts.sentTurn(for: slot))
        chat.draft = "Next"
        XCTAssertTrue(chat.canSend)
        chat.leave()
    }

    func testAFailedHistoryReadKeepsTheMessageUntilOneSucceeds() async throws {
        let before = try await chatStore()
        try await send("Waiting", in: try await openChat(before, holding: []))
        before.close()

        let store = try await chatStore()
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        await chat.open()
        XCTAssertEqual(chat.failure?.recovery, .reloadHistory)
        chat.draft = "Next"
        XCTAssertFalse(chat.canSend)
        XCTAssertNotNil(drafts.sentTurn(for: slot))

        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        chat.retry()
        try await until("handed back") { chat.draft == "Waiting\n\nNext" }
        XCTAssertNil(chat.failure)
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(transport.requests(to: "chat/stream").count, 1)
    }

    func testANewChatThatWasNeverNamedPointsToTheListOnceAfterARelaunch() async throws {
        let before = try await chatStore()
        try await send("First words", in: try XCTUnwrap(before.newConversation()))
        before.close()

        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        XCTAssertEqual(chat.failure?.kind, .checkChats)
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["First words"])
        store.close()
        let later = try await chatStore()
        XCTAssertEqual(try XCTUnwrap(later.newConversation()).isUnstartedNewChat, true, "it is told once")
        XCTAssertEqual(transport.requests(to: "chat/stream").count, 1)
    }

    func testANewChatNamedBeforeTheEndIsDecidedUnderItsKey() async throws {
        let before = try await chatStore()
        let fresh = try XCTUnwrap(before.newConversation())
        try await send("First words", in: fresh)
        transport.reply("/sessions", json: #"{"sessions":[],"total":0,"limit":50,"offset":0}"#)
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"\#(sessionKey)","agent_key":"super-agent"}"#))
        try await until("named") { fresh.sessionKey == self.sessionKey }
        before.close()

        let store = try await chatStore()
        let chat = store.conversation(sessionKey: sessionKey)
        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        await chat.open()
        XCTAssertEqual(chat.draft, "First words")
        XCTAssertEqual(try XCTUnwrap(store.newConversation()).isUnstartedNewChat, true, "nothing is left in the new chat's slot")
    }

    func testAnsweredStoppedAndSignedOutTurnsLeaveNothingBehind() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await send("Answered", in: chat)
        XCTAssertEqual(drafts.sentTurn(for: slot)?.text, "Answered")
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_1","session_key":"\#(listedKey)","agent_key":"super-agent"}"#))
        transport.feed(0, Self.frame("message.completed", #"{"message":{"role":"assistant","content":"Reply","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await until("answered") { chat.phase == .idle }
        XCTAssertNil(drafts.sentTurn(for: slot))

        try await send("Stopped", in: chat)
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        chat.stop()
        XCTAssertNil(drafts.sentTurn(for: slot))
        try await until("stopped") { chat.phase == .idle }

        try await send("Private", in: chat)
        store.close()
        ChatStore.removeAllDrafts(drafts)
        try await settle()
        XCTAssertNil(drafts.sentTurn(for: slot))
        XCTAssertEqual(drafts.keys(withPrefix: ""), [])
    }
}
