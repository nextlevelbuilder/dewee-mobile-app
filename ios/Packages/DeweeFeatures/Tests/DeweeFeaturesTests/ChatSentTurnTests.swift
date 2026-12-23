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
    /// The texts of the messages kept beside the listed chat's draft.
    private var kept: [String] { drafts.sentTurns(for: slot).map(\.text) }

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

    /// Has the server answer the message sent last, then its history read back as `messages`.
    private func answer(in chat: ChatConversation, holding messages: [(String, String, String)]) async throws {
        // The page goes on where the chat's last read ended.
        let page = Self.history(messages, next: "after-\(messages.last?.0 ?? "")")
        transport.reply("chat/history", json: page.replacingOccurrences(
            of: #""cursor":"c0""#, with: #""cursor":"\#(chat.transcript.nextCursor ?? "c0")""#))
        transport.feed(transport.openedStreams - 1, Self.frame(
            "message.completed", #"{"message":{"role":"assistant","content":"Reply","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await until("the read back") { chat.phase == .idle && chat.transcript.messages.last?.id == messages.last?.0 }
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
            XCTAssertEqual(again.draft, "Next", "what is being written stays as it is")
            XCTAssertEqual(again.waitingMessages.map(\.text), ["Unsent"], "kept until the person takes it, \(time) relaunch")
            again.draft = time == "first" ? "Next" : ""
            store.close()
        }
        let last = try await chatStore(drafts: ChatDraftStore(fileURL: file))
        let free = last.conversation(for: last.sessions[0])
        XCTAssertEqual(free.draft, "Unsent", "an empty composer takes it")
        XCTAssertEqual(free.waitingMessages, [])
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
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Same"], "an equal earlier message is not taken for it")
        XCTAssertEqual(chat.transcript.messages.map(\.id), ["m0", "m1"])
        XCTAssertTrue(chat.canSend)
        XCTAssertNil(chat.failure)
        XCTAssertEqual(kept, ["Same"])
        chat.useWaitingMessage(chat.waitingMessages[0].id)
        XCTAssertEqual(chat.draft, "Same\n\nNext")
        XCTAssertEqual(kept, [])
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
        XCTAssertEqual(kept, [])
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
        XCTAssertEqual(kept.count, 1)

        chat.dismissFailure()
        XCTAssertTrue(chat.canSend, "the person writes on")
        XCTAssertEqual(kept, ["Maybe"], "closing a notice deletes no text")
        XCTAssertEqual(chat.transcript.messages.last?.content, "Maybe")
    }

    func testAReplyStillRunningAfterARelaunchDecidesWhenItEnds() async throws {
        let before = try await chatStore()
        try await send("Long job", in: try await openChat(before, holding: []))
        before.close()

        let store = try await chatStore(runStatus: true)
        transport.reply("/status", json: #"{"running":true,"run_id":"run_a"}"#)
        let chat = try await openChat(store, holding: [("m0", "user", "Older")])
        try await until("following") { chat.phase == .following && self.clock.waits.count == 1 }
        XCTAssertEqual(kept.count, 1)
        transport.reply("/status", json: #"{"running":false}"#)
        transport.reply("chat/history", json: Self.history([("m1", "user", "Long job"), ("m2", "assistant", "Done.")]))
        clock.tick()
        try await until("decided") { chat.phase == .idle && chat.transcript.messages.last?.id == "m2" }
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(kept, [])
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
        XCTAssertEqual(kept.count, 1)

        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        chat.retry()
        try await until("handed back") { chat.waitingMessages.map(\.text) == ["Waiting"] }
        XCTAssertNil(chat.failure)
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(transport.requests(to: "chat/stream").count, 1)
    }

    func testAFirstMessageOfAChatThatWasNeverNamedStaysReadable() async throws {
        let before = try await chatStore()
        try await send("First words", in: try XCTUnwrap(before.newConversation()))
        before.close()

        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        XCTAssertEqual(chat.draft, "", "it is not offered for a second send")
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["First words"])
        XCTAssertEqual(chat.waitingMessages.first?.standing, .unnamed)
        XCTAssertTrue(chat.isUnstartedNewChat)
        store.close()
        let later = try await chatStore()
        let again = try XCTUnwrap(later.newConversation())
        XCTAssertEqual(again.waitingMessages.map(\.text), ["First words"], "no history can decide, so it stays until the person does")
        again.removeWaitingMessage(again.waitingMessages[0].id)
        XCTAssertEqual(drafts.keys(withPrefix: ""), [])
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
        XCTAssertEqual(kept, ["Answered"])
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_1","session_key":"\#(listedKey)","agent_key":"super-agent"}"#))
        transport.feed(0, Self.frame("message.completed", #"{"message":{"role":"assistant","content":"Reply","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await until("answered") { chat.phase == .idle }
        XCTAssertEqual(kept, [])

        try await send("Stopped", in: chat)
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        transport.reply("chat/history", json: Self.history([("m0", "user", "Answered"), ("m1", "assistant", "Reply"), ("m2", "user", "Stopped")]))
        chat.stop()
        try await until("stopped") { chat.phase == .idle && self.kept.isEmpty }
        XCTAssertEqual(chat.draft, "")
        XCTAssertNil(chat.failure)

        try await send("Private", in: chat)
        store.close()
        ChatStore.removeAllDrafts(drafts)
        try await settle()
        XCTAssertEqual(kept, [])
        XCTAssertEqual(drafts.keys(withPrefix: ""), [])
    }

    // MARK: Several messages

    func testAMessageStillUndecidedSurvivesTheNextOneAndARelaunch() async throws {
        let before = try await chatStore()
        let chat = try await openChat(before, holding: [])
        try await sendAndDrop("First", in: chat)
        try await send("Second", in: chat)
        XCTAssertEqual(chat.transcript.messages.filter { $0.role == .user }.map(\.delivery), [.notConfirmed, .sent])
        before.close()
        XCTAssertEqual(kept, ["First", "Second"])

        let store = try await chatStore()
        let stored = [("m0", "user", "Second"), ("m1", "assistant", "Reply")]
        transport.reply("chat/history", json: Self.history(stored))
        let again = try await openChat(store, holding: stored)
        XCTAssertEqual(again.draft, "First", "only the one that did not arrive comes back")
        XCTAssertEqual(again.transcript.messages.map(\.id), ["m0", "m1"])
        XCTAssertEqual(again.waitingMessages, [])
        XCTAssertEqual(kept, [])
        XCTAssertEqual(transport.openedStreams, 2, "nothing is sent again by itself")
    }

    func testAnAnswerToTheNextMessageDecidesTheOneBefore() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("Lost", in: chat)
        try await send("Asked", in: chat)
        chat.draft = "Typing"
        try await answer(in: chat, holding: [("m0", "user", "Asked"), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Lost"])
        XCTAssertEqual(chat.draft, "Typing")

        try await sendAndDrop("Arrived", in: chat)
        try await send("More", in: chat)
        try await answer(in: chat, holding: [("m2", "user", "Arrived"), ("m3", "user", "More"), ("m4", "assistant", "Reply")])
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Lost"], "one that arrived is not offered")
        XCTAssertEqual(kept, ["Lost"])
        XCTAssertEqual(chat.transcript.messages.map(\.id), ["m0", "m1", "m2", "m3", "m4"])
    }

    func testAMessageThatNeverLeftIsShownOnceTheNextIsSent() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        transport.failNextStream(Self.notConnected)
        chat.draft = "Offline"
        chat.send()
        try await until("offline") { chat.failure?.recovery == .resend("Offline") }
        XCTAssertEqual(chat.waitingMessages, [], "the chat shows it beside its Retry")
        try await send("Online", in: chat)
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Offline"])
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["Online", ""])
        XCTAssertEqual(kept, ["Offline", "Online"])
        try await answer(in: chat, holding: [("m0", "user", "Online"), ("m1", "assistant", "Reply")])

        chat.draft = "More"
        chat.useWaitingMessage(chat.waitingMessages[0].id)
        XCTAssertEqual(chat.draft, "Offline\n\nMore")
        XCTAssertEqual(chat.waitingMessages, [])
        XCTAssertEqual(kept, [])
        XCTAssertEqual(drafts.draft(for: slot), "Offline\n\nMore")
    }

    func testRetryingReplacesItsOwnMessageOnly() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        for text in ["One", "Two"] {
            transport.failNextStream(Self.notConnected)
            chat.draft = text
            chat.send()
            try await until("offline") { chat.failure?.recovery == .resend(text) }
        }
        chat.retry()
        try await until("the stream") { self.transport.openedStreams == 1 }
        XCTAssertEqual(kept, ["One", "Two"])
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["One"])
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["Two", ""])
    }

    func testSeveralLostMessagesComeBackInOrder() async throws {
        let before = try await chatStore()
        let chat = try await openChat(before, holding: [])
        for text in ["One", "Two", "Three"] { try await sendAndDrop(text, in: chat) }
        before.close()

        let store = try await chatStore()
        transport.reply("chat/history", json: Self.empty)
        let again = try await openChat(store, holding: [])
        XCTAssertEqual(again.draft, "One")
        XCTAssertEqual(again.waitingMessages.map(\.text), ["Two", "Three"])
        XCTAssertEqual(kept, ["Two", "Three"])
        XCTAssertTrue(again.canSend)
        again.removeWaitingMessage(again.waitingMessages[0].id)
        XCTAssertEqual(kept, ["Three"])
        XCTAssertEqual(again.draft, "One")
    }

    func testTheSameTextSentTwiceIsCountedTwice() async throws {
        let before = try await chatStore()
        let chat = try await openChat(before, holding: [("m0", "user", "ok")])
        try await sendAndDrop("ok", in: chat)
        try await sendAndDrop("ok", in: chat)
        before.close()

        let store = try await chatStore()
        let stored = [("m0", "user", "ok"), ("m1", "user", "ok")]
        transport.reply("chat/history", json: Self.history(stored))
        let again = try await openChat(store, holding: stored)
        XCTAssertEqual(again.draft, "ok", "one arrived, so one comes back")
        XCTAssertEqual(kept, [])
    }

    func testAnEqualMessageThatWasAnsweredIsNotTakenForTheLostOne() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("ok", in: chat)
        try await send("ok", in: chat)
        try await answer(in: chat, holding: [("m0", "user", "ok"), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.draft, "ok")
        XCTAssertEqual(kept, [])
    }

    func testEveryUndecidedMessageStaysVisibleWhileTheServerCannotSay() async throws {
        let before = try await chatStore()
        let first = try await openChat(before, holding: [])
        try await sendAndDrop("One", in: first)
        try await sendAndDrop("Two", in: first)
        before.close()

        let store = try await chatStore(runStatus: true)
        transport.reply("/status", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        let chat = try await openChat(store, holding: [("m0", "user", "Older")])
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["Older", "One", "Two"])
        XCTAssertEqual(chat.failure?.recovery, .reconcile("Two"))
        chat.draft = "Next"
        XCTAssertFalse(chat.canSend)
        XCTAssertEqual(kept, ["One", "Two"])
    }

    func testAFullListHoldsSendingAndDropsNothing() async throws {
        let store = try await chatStore()
        listedKey = store.sessions[0].key
        let texts = (0..<ChatConversation.maximumSentTurns).map { "Message \($0)" }
        drafts.setSentTurns(texts.map { SentTurn(text: $0, messagesBefore: 0, standing: .notSent) }, for: slot, draft: "Next")
        let chat = try await openChat(store, holding: [])
        XCTAssertEqual(chat.waitingMessages.map(\.text), texts)
        XCTAssertTrue(chat.isWaitingFull)
        XCTAssertFalse(chat.canSend)
        chat.draft = "Still writing"
        XCTAssertEqual(chat.draft, "Still writing")
        chat.send()
        XCTAssertEqual(transport.openedStreams, 0)
        XCTAssertEqual(kept, texts)

        chat.removeWaitingMessage(chat.waitingMessages[0].id)
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(kept, Array(texts.dropFirst()))
    }

    func testARefusedMessageIsKeptWhenItsFailureIsClosed() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        transport.failNextStream(RelayError.server(status: 403, code: "forbidden", message: "", retryAfterSeconds: nil, requestID: "req-403"))
        chat.draft = "Refused"
        chat.send()
        try await until("refused") { chat.failure?.kind == .accessEnded }
        XCTAssertEqual(kept, ["Refused"])
        chat.dismissFailure()
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Refused"])
        XCTAssertEqual(chat.transcript.messages, [])
    }

    func testAnUnnamedFirstMessageDoesNotFollowTheNextChatsHistory() async throws {
        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        try await send("Maybe a chat", in: chat)
        transport.finish(0)
        try await until("unknown") { chat.failure?.kind == .unknownOutcome }
        try await send("Again", in: chat)
        XCTAssertEqual(chat.waitingMessages.map(\.standing), [.unnamed], "the next chat's history says nothing about it")
        transport.reply("/sessions", json: #"{"sessions":[],"total":0,"limit":50,"offset":0}"#)
        transport.feed(1, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"\#(sessionKey)","agent_key":"super-agent"}"#))
        try await until("named") { chat.sessionKey == self.sessionKey }
        try await answer(in: chat, holding: [("m0", "user", "Again"), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Maybe a chat"])
        XCTAssertEqual(drafts.sentTurns(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: sessionKey)).map(\.text), ["Maybe a chat"])
    }

    func testChoosingAnAgentTakesTheWaitingMessagesAlong() async throws {
        let slot = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "new-a")
        drafts.setSentTurns([SentTurn(text: "Waiting", messagesBefore: 0, standing: .notSent)], for: slot, draft: "Next")
        let store = try await chatStore()
        let plain = try XCTUnwrap(store.newConversation())
        let writer = try XCTUnwrap(store.chooseAgent("writer", for: plain))
        XCTAssertEqual(writer.draft, "Next")
        XCTAssertEqual(writer.waitingMessages.map(\.text), ["Waiting"])
        XCTAssertEqual(plain.waitingMessages, [])
        XCTAssertEqual(drafts.keys(withPrefix: ""), [ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: writer.id)])
    }

    func testSigningOutRemovesEveryKeptMessage() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("One", in: chat)
        try await send("Two", in: chat)
        store.close()
        ChatStore.removeAllDrafts(drafts)
        transport.finish(1)
        try await settle()
        XCTAssertEqual(kept, [])
        XCTAssertEqual(chat.waitingMessages, [])
        XCTAssertEqual(drafts.keys(withPrefix: ""), [])
    }

    func testAMessageRefusedWhileAnotherReplyRunsWaitsBesideWhatIsBeingWritten() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        transport.failNextStream(RelayError.server(
            status: 409, code: "run_in_progress", message: "", retryAfterSeconds: nil, requestID: "req-409"))
        chat.draft = "Too early"
        chat.send()
        chat.draft = "Meanwhile"
        try await until("refused") { chat.failure?.kind == .replyInProgress }
        XCTAssertEqual(chat.draft, "Meanwhile")
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Too early"])
        XCTAssertEqual(kept, ["Too early"])
        XCTAssertEqual(transport.openedStreams, 0)
    }

    func testClosingTheFailureOfAnUnsentMessageGivesItBack() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        transport.failNextStream(Self.notConnected)
        chat.draft = "Unsent"
        chat.send()
        try await until("offline") { chat.failure?.recovery == .resend("Unsent") }
        chat.dismissFailure()
        XCTAssertEqual(chat.draft, "Unsent")
        XCTAssertEqual(chat.transcript.messages, [])
        XCTAssertEqual(kept, [])
        XCTAssertEqual(drafts.draft(for: slot), "Unsent")
    }

    func testStoppingTheNextReplyStillDecidesTheMessageBefore() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("Lost", in: chat)
        try await send("Stopped", in: chat)
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        for _ in 0..<2 { transport.reply("chat/history", json: Self.history([("m0", "user", "Stopped")])) }
        chat.stop()
        try await until("decided") { chat.draft == "Lost" }
        XCTAssertEqual(kept, [])
        XCTAssertEqual(transport.openedStreams, 2)
    }

    // MARK: Stopping, closing a notice, leaving

    func testAMessageStoppedBeforeTheChatHadItComesBack() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await send("Too quick", in: chat)
        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        chat.stop()
        XCTAssertEqual(kept, ["Too quick"], "until history was read nobody knows whether the chat has it")
        try await until("handed back") { chat.phase == .idle && chat.draft == "Too quick" }
        XCTAssertEqual(kept, [])
        XCTAssertEqual(chat.transcript.messages, [])
        XCTAssertEqual(transport.openedStreams, 1)
    }

    func testAnUnconfirmedStopKeepsTheMessageForTheNextRun() async throws {
        let before = try await chatStore()
        let chat = try await openChat(before, holding: [])
        try await send("Stopped", in: chat)
        transport.reply("chat/abort", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        chat.stop()
        try await until("unconfirmed") { chat.failure?.kind == .stopUnconfirmed }
        before.close()
        XCTAssertEqual(kept, ["Stopped"])

        let store = try await chatStore()
        transport.reply("chat/history", json: Self.empty)
        let again = try await openChat(store, holding: [])
        XCTAssertEqual(again.draft, "Stopped")
    }

    func testAFirstMessageStoppedBeforeItsChatWasNamedIsKept() async throws {
        let before = try await chatStore()
        let chat = try XCTUnwrap(before.newConversation())
        try await send("First words", in: chat)
        chat.stop()
        try await until("stopped") { chat.phase == .idle }
        before.close()

        let store = try await chatStore()
        let again = try XCTUnwrap(store.newConversation())
        XCTAssertEqual(again.waitingMessages.map(\.text), ["First words"])
        XCTAssertEqual(again.waitingMessages.first?.standing, .unnamed)
    }

    func testAMessageWhoseNoticeWasClosedIsDecidedByTheNextRead() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("Lost", in: chat)
        chat.dismissFailure()
        XCTAssertEqual(kept, ["Lost"])
        try await send("Asked", in: chat)
        chat.draft = "Typing"
        try await answer(in: chat, holding: [("m0", "user", "Asked"), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.waitingMessages.map(\.text), ["Lost"])
        XCTAssertEqual(kept, ["Lost"])
    }

    func testClosingAnotherNoticeLooksUpTheMessageBefore() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        try await sendAndDrop("Dropped", in: chat)
        transport.failNextStream(Self.notConnected)
        chat.draft = "Offline"
        chat.send()
        try await until("offline") { chat.failure?.recovery == .resend("Offline") }
        for _ in 0..<2 { transport.reply("chat/history", json: Self.empty) }
        chat.dismissFailure()
        try await until("looked up") { chat.waitingMessages.map(\.text) == ["Dropped"] }
        XCTAssertEqual(chat.draft, "Offline")
    }

    func testOtherSpacingInHistoryIsStillTheSameMessage() async throws {
        let before = try await chatStore()
        try await sendAndDrop("One\r\n\r\nTwo  three", in: try await openChat(before, holding: []))
        before.close()
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [("m0", "user", "One\\n\\nTwo three"), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(kept, [])
    }

    /// What the server writes after the part it kept of a message above its size limit, as JSON text.
    private static let notice = #"\n\n[System: Message was truncated from 40000 to 32000 characters due to size limit. Please send less.]"#

    /// Whether the message was found in a chat that holds `stored`, after its outcome was unknown. One
    /// that is not found is looked for in a second read.
    private func arrived(_ text: String, storedAs stored: String, reads: Int = 1) async throws -> Bool {
        let before = try await chatStore()
        try await sendAndDrop(text, in: try await openChat(before, holding: []))
        before.close()
        let store = try await chatStore()
        let messages = [("m0", "user", stored), ("m1", "assistant", "Reply")]
        for _ in 1..<reads { transport.reply("chat/history", json: Self.history(messages)) }
        let chat = try await openChat(store, holding: messages)
        XCTAssertEqual(kept, [])
        XCTAssertNil(chat.failure)
        defer {
            chat.draft = ""
            store.close()
        }
        if chat.draft.isEmpty { return true }
        XCTAssertEqual(chat.draft, text, "it comes back whole")
        return false
    }

    func testAMessageTheServerShortenedDidArrive() async throws {
        let long = String(repeating: "Một hai ba ", count: 300) + "hết"
        let part = String(long.prefix(2001))
        let whole = try await arrived(long, storedAs: part + Self.notice)
        XCTAssertTrue(whole)
        let halfLetter = try await arrived(long, storedAs: part + "\u{FFFD}\u{FFFD}" + Self.notice)
        XCTAssertTrue(halfLetter, "a letter cut in half")
        // The first letter with an accent of its own code point, cut before the accent.
        let loose = long.decomposedStringWithCanonicalMapping
        let bare = String(String.UnicodeScalarView(loose.unicodeScalars.prefix(2)))
        let accent = try await arrived(loose, storedAs: bare + Self.notice)
        XCTAssertTrue(accent, "a letter cut from its accent")
    }

    func testOnlyTheSentTextWithTheNoticeCountsAsShortened() async throws {
        let long = String(repeating: "Một hai ba ", count: 300) + "hết"
        let part = String(long.prefix(2001))
        for (stored, why) in [
            ("Bốn " + part + Self.notice, "other words"),
            (part, "no notice"),
            (part + Self.notice + " And more", "the notice is not the end"),
            (part + #"\n\n[System: Something else.]"#, "another notice"),
            (Self.notice, "nothing was kept"),
        ] {
            let found = try await arrived(long, storedAs: stored, reads: 2)
            XCTAssertFalse(found, why)
        }
    }

    func testOneShortenedMessageStandsForOneSentMessage() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store, holding: [])
        let start = String(repeating: "word ", count: 300)
        try await sendAndDrop(start + "first end", in: chat)
        try await send(start + "second end", in: chat)
        try await answer(in: chat, holding: [("m0", "user", start + Self.notice), ("m1", "assistant", "Reply")])
        XCTAssertEqual(chat.draft, start + "first end", "the stored one is the answered one")
        XCTAssertEqual(kept, [])
    }

    func testAMessageSentFromTheListedCopyOfANewChatWaitsForItsOwnReply() async throws {
        let store = try await chatStore(runStatus: true)
        let chat = try XCTUnwrap(store.newConversation())
        try await send("Hello", in: chat)
        let fromList = store.conversation(sessionKey: sessionKey)
        transport.reply("chat/history", json: Self.empty)
        transport.reply("/status", json: #"{"running":false}"#)
        await fromList.open()
        try await until("asked") { self.transport.requests(to: "/status").count == 1 }
        try await send("Second", in: fromList)
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_1","session_key":"\#(sessionKey)","agent_key":"super-agent"}"#))
        try await until("the key") { chat.sessionKey != nil }

        transport.reply("/status", json: #"{"running":true,"run_id":"run_2"}"#)
        transport.reply("chat/history", json: Self.history([("m0", "user", "Hello"), ("m1", "assistant", "Reply")]))
        transport.feed(0, Self.frame(
            "message.completed", #"{"message":{"role":"assistant","content":"Reply","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await until("the reply to the second") { chat.phase == .following || !chat.draft.isEmpty }
        XCTAssertEqual(chat.draft, "", "it is being answered, so it is not offered for a second send")

        transport.reply("/status", json: #"{"running":false}"#)
        transport.reply("chat/history", json: Self.history([
            ("m0", "user", "Hello"), ("m1", "assistant", "Reply"), ("m2", "user", "Second"), ("m3", "assistant", "Reply"),
        ]))
        try await until("the wait") { self.clock.waits.count == 1 }
        clock.tick()
        try await until("decided") { chat.phase == .idle && chat.transcript.messages.count == 4 }
        let slot = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: sessionKey)
        XCTAssertEqual(drafts.sentTurns(for: slot), [])
        XCTAssertEqual(chat.draft, "")
        store.close()
    }

    func testANewChatThatHoldsAMessageIsFoundAgainWithoutARelaunch() async throws {
        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        transport.failNextStream(Self.notConnected)
        chat.draft = "Offline"
        chat.send()
        try await until("offline") { chat.failure?.recovery == .resend("Offline") }
        chat.leave()
        XCTAssertTrue(try XCTUnwrap(store.newConversation()) === chat, "its text is nowhere else")
        chat.dismissFailure()
        XCTAssertEqual(chat.draft, "Offline")
    }
}
