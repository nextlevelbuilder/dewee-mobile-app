import DeweeCore
import DeweeTestSupport
import XCTest

final class ChatTranscriptTests: XCTestCase {
    private func page(_ fixture: String) throws -> ChatHistoryPage {
        try JSONDecoder().decode(ChatHistoryPage.self, from: ConformanceFixtures.data(fixture))
    }

    private func page(cursor: String, next: String, reset: Bool = false, _ messages: [ChatHistoryMessage]) -> ChatHistoryPage {
        ChatHistoryPage(sessionKey: "s", cursor: cursor, nextCursor: next, reset: reset, messages: messages)
    }

    func testHistoryShowsUserAndAssistantButNotToolOutput() throws {
        var transcript = ChatTranscript()
        transcript.applyHistory(try page("fixtures/http/chat-history-ok.json"))
        XCTAssertEqual(transcript.messages.map(\.id), ["m0", "m3"])
        XCTAssertEqual(transcript.messages.map(\.role), [.user, .assistant])
        XCTAssertTrue(transcript.messages.allSatisfy { $0.delivery == .stored })
        XCTAssertEqual(transcript.nextCursor, "4")
    }

    func testStreamingTurnThenHistoryFollowReplacesLocalCopies() {
        var transcript = ChatTranscript()
        transcript.applyHistory(page(cursor: "0", next: "2", [
            ChatHistoryMessage(id: "m0", role: .user, content: "Q1", createdAt: ""),
            ChatHistoryMessage(id: "m1", role: .assistant, content: "A1", createdAt: ""),
        ]))
        transcript.beginTurn("Q2")
        XCTAssertTrue(transcript.isStreaming)
        transcript.apply(.messageDelta("A"))
        transcript.apply(.messageDelta("2"))
        XCTAssertEqual(transcript.messages.last?.content, "A2")
        XCTAssertEqual(transcript.messages.last?.delivery, .streaming)
        transcript.apply(.messageCompleted(content: "A2 final"))
        XCTAssertFalse(transcript.isStreaming)
        XCTAssertEqual(transcript.messages.last?.delivery, .sent)

        let landed = transcript.applyHistory(page(cursor: "2", next: "4", [
            ChatHistoryMessage(id: "m2", role: .user, content: "Q2", createdAt: ""),
            ChatHistoryMessage(id: "m3", role: .assistant, content: "A2 final", createdAt: ""),
        ]))
        XCTAssertTrue(landed)
        XCTAssertEqual(transcript.messages.map(\.id), ["m0", "m1", "m2", "m3"], "nothing shown twice")
        XCTAssertTrue(transcript.local.isEmpty)
    }

    func testRepeatedPageIsNotDuplicated() {
        var transcript = ChatTranscript()
        let first = page(cursor: "0", next: "1", [ChatHistoryMessage(id: "m0", role: .user, content: "Q", createdAt: "")])
        transcript.applyHistory(first)
        transcript.applyHistory(page(cursor: "0", next: "1", [ChatHistoryMessage(id: "m0", role: .user, content: "Q", createdAt: "")]))
        XCTAssertEqual(transcript.messages.count, 1)
    }

    func testResetReplacesStoredMessages() throws {
        var transcript = ChatTranscript()
        transcript.applyHistory(try page("fixtures/http/chat-history-ok.json"))
        transcript.applyHistory(try page("fixtures/http/chat-history-reset.json"))
        XCTAssertEqual(transcript.messages.map(\.content), ["Synthetic summary after the session was replaced."])
        XCTAssertEqual(transcript.nextCursor, "1")
    }

    func testStoppedTurnKeepsPartialReply() {
        var transcript = ChatTranscript()
        transcript.beginTurn("Q")
        transcript.apply(.messageDelta("partial"))
        transcript.endTurn(stopped: true)
        XCTAssertEqual(transcript.messages.map(\.delivery), [.sent, .stopped])
        XCTAssertEqual(transcript.messages.last?.content, "partial")
    }

    func testStoppedReplySurvivesHistoryWithoutAStoredReply() {
        var transcript = ChatTranscript()
        transcript.applyHistory(page(cursor: "0", next: "0", []))
        transcript.beginTurn("Q")
        transcript.apply(.messageDelta("partial"))
        transcript.endTurn(stopped: true)
        transcript.applyHistory(page(cursor: "0", next: "1", [ChatHistoryMessage(id: "m0", role: .user, content: "Q", createdAt: "")]))
        XCTAssertEqual(transcript.messages.map(\.content), ["Q", "partial"])
        transcript.applyHistory(page(cursor: "1", next: "2", [ChatHistoryMessage(id: "m1", role: .assistant, content: "partial", createdAt: "")]))
        XCTAssertEqual(transcript.messages.map(\.id), ["m0", "m1"], "the stored reply replaces the local copy")
    }

    func testStoppedTurnWithoutReplyDropsEmptyBubble() {
        var transcript = ChatTranscript()
        transcript.beginTurn("Q")
        transcript.endTurn(stopped: true)
        XCTAssertEqual(transcript.messages.map(\.role), [.user])
    }

    func testFailedTurnIsMarkedNotConfirmedAndCanBeDropped() {
        var transcript = ChatTranscript()
        transcript.beginTurn("Q", id: "q")
        transcript.apply(.messageDelta("par"))
        transcript.endTurn(stopped: false)
        XCTAssertEqual(transcript.messages.map(\.delivery), [.notConfirmed, .notConfirmed])
        transcript.showUnconfirmed("Q", id: "q")
        transcript.showUnconfirmed("R", id: "r")
        XCTAssertEqual(transcript.messages.map(\.content), ["Q", "par", "R"], "a message is shown once")
        transcript.removeUnconfirmed("q")
        XCTAssertEqual(transcript.messages.map(\.content), ["R"], "only that turn goes")
        transcript.beginTurn("S", id: "s")
        transcript.removeUnconfirmed("s")
        XCTAssertTrue(transcript.showsLocally("s"), "a message on its way stays")
    }

    func testFollowWithoutUserMessageReportsTurnNotLanded() {
        var transcript = ChatTranscript()
        transcript.applyHistory(page(cursor: "0", next: "0", []))
        transcript.beginTurn("Q")
        transcript.endTurn(stopped: false)
        XCTAssertFalse(transcript.applyHistory(page(cursor: "0", next: "0", [])))
    }
}
