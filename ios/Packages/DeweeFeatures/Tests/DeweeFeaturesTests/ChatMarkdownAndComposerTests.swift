@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

final class ChatMarkdownTests: XCTestCase {
    func testCommonBlocks() {
        let text = "# Title #\nOne\ntwo\n\n- a\n  - b\n- [x] c\n\n1. first\n2) second\n\n---\n```swift\nlet a = 1\n```\n| A | B |\n|---|:-:|\n| 1 | `x|y` |\n| 2 |"
        XCTAssertEqual(ChatMarkdown.blocks(text), [
            .heading(level: 1, text: "Title"),
            .paragraph("One\ntwo"),
            .list([
                .init(marker: .bullet, depth: 0, text: "a"), .init(marker: .bullet, depth: 1, text: "b"),
                .init(marker: .task(done: true), depth: 0, text: "c"), .init(marker: .number(1), depth: 0, text: "first"),
                .init(marker: .number(2), depth: 0, text: "second"),
            ]),
            .rule,
            .code(language: "swift", code: "let a = 1"),
            .table(header: ["A", "B"], rows: [["1", "`x|y`"], ["2", ""]]),
        ])
    }

    func testCallouts() {
        XCTAssertEqual(ChatMarkdown.blocks("> [!WARNING] Careful\n> **Hot**"), [.callout(.warning, title: "Careful", [.paragraph("**Hot**")])])
        XCTAssertEqual(ChatMarkdown.blocks("> [!note]\n> - a"), [.callout(.note, title: nil, [.list([.init(marker: .bullet, depth: 0, text: "a")])])])
        XCTAssertEqual(ChatMarkdown.blocks("> [!LATER]\n> x"), [.quote([.paragraph("[!LATER]\nx")])], "an unknown kind is a quote")
    }

    func testAnOpenFenceIsCodeAndOddLanguagesAreDropped() {
        XCTAssertEqual(ChatMarkdown.blocks("```\n# not a title"), [.code(language: nil, code: "# not a title")])
        XCTAssertEqual(ChatMarkdown.blocks("```<b>\nx\n```"), [.code(language: nil, code: "x")])
        XCTAssertEqual(ChatMarkdown.blocks("````\n```\n````"), [.code(language: nil, code: "```")])
    }

    func testDeepQuotesEnd() {
        let blocks = ChatMarkdown.blocks(String(repeating: ">", count: 5000) + " x")
        XCTAssertEqual(blocks.count, 1)
    }

    func testHTMLStaysText() {
        XCTAssertEqual(ChatMarkdown.blocks("<script>a()</script>"), [.paragraph("<script>a()</script>")])
    }

    func testHiddenTextIsToldApart() {
        XCTAssertEqual(ChatSpoiler.parts("It was ||the *cook*||."), [.text("It was "), .hidden("the *cook*"), .text(".")])
        XCTAssertEqual(ChatSpoiler.parts("`a || b || c`"), [.text("`a || b || c`")], "code keeps its bars")
        XCTAssertEqual(ChatSpoiler.parts("a || b"), [.text("a || b")])
        XCTAssertFalse(ChatSpoiler.hasHidden("|| ||"))
        XCTAssertEqual(ChatSpoiler.text("a ||b||", cover: "***"), "a ***")
        XCTAssertEqual(ChatSpoiler.text("a ||b||", cover: nil), "a b")
    }

    func testLinksOpenOnlyPlainWebPagesAndThisMessagesFiles() throws {
        let file = try XCTUnwrap(ChatFileRef(path: "/v1/files/a.pdf", fileName: "a.pdf", mimeType: "application/pdf", kind: .document))
        XCTAssertEqual(ChatLink.destination("https://dewee.sh/x"), .web(URL(string: "https://dewee.sh/x")!))
        for raw in ["javascript:alert(1)", "file:///etc/passwd", "dewee://open", "tel:123", "https://bank.example@other.example/", "https:///x", "data:text/html,x", "//other.example", "", "https://a.example/\u{0}", "/v1/files/other.pdf"] {
            XCTAssertNil(ChatLink.destination(raw, files: [file]), raw)
        }
        XCTAssertEqual(ChatLink.destination("/v1/files/a.pdf?ft=abc", files: [file]), .file(file))
    }

    func testALinkThatNamesAnotherSiteIsFound() throws {
        let url = try XCTUnwrap(URL(string: "https://www.dewee.sh/pricing"))
        for honest in ["pricing", "dewee.sh", "https://dewee.sh/pricing", "Read more.", "v1.2", "see dewee.sh or bank.example"] {
            XCTAssertFalse(ChatLink.hidesTarget(text: honest, url: url), honest)
        }
        for other in ["bank.example", "https://Bank.example/login", "http://dewee.sh.bank.example"] {
            XCTAssertTrue(ChatLink.hidesTarget(text: other, url: url), other)
        }
    }

    func testFileTokensAreRemovedEverywhere() {
        XCTAssertEqual(ChatText.withoutFileTokens("see /v1/files/a.pdf?ft=ab.c-d and /v1/media/b?x=1&ft=zz&y=2"), "see /v1/files/a.pdf and /v1/media/b?x=1&y=2")
        XCTAssertEqual(ChatText.withoutFileTokens("https://shop.example/?ft=12"), "https://shop.example/?ft=12", "other addresses are left alone")
        XCTAssertEqual(ChatText.copied(" [a](/v1/files/a?ft=k) \n"), "[a](/v1/files/a)")
        XCTAssertEqual(ChatMarkdown.blocks("/v1/files/a?ft=k"), [.paragraph("/v1/files/a")])
    }
}

@MainActor
final class ChatScrollFollowerTests: XCTestCase {
    func testGrowingTextIsFollowedUntilThePersonScrollsUp() async {
        let follower = ChatScrollFollower()
        follower.measured(top: 0, bottom: 300, height: 600)
        follower.measured(top: 0, bottom: 900, height: 600)
        XCTAssertTrue(follower.isFollowing, "the text grew")
        follower.measured(top: -300, bottom: 600, height: 600)
        for step in 1...4 { follower.measured(top: -300 + CGFloat(step) * 15, bottom: 600 + CGFloat(step) * 15, height: 600) }
        XCTAssertFalse(follower.isFollowing, "small steps add up")
        follower.measured(top: -240, bottom: 1400, height: 600)
        XCTAssertFalse(follower.isFollowing, "new text does not pull the person back")
        follower.measured(top: -790, bottom: 610, height: 600)
        XCTAssertTrue(follower.isFollowing, "back at the end")
    }

    func testRowsMeasuredLateAreNotThePersonScrolling() async {
        let follower = ChatScrollFollower()
        XCTAssertFalse(follower.measured(top: -1_400, bottom: 600, height: 600))
        XCTAssertTrue(follower.measured(top: -900, bottom: 700, height: 600), "the end has to be shown again")
        XCTAssertTrue(follower.isFollowing)
        XCTAssertFalse(follower.measured(top: -1_000, bottom: 600, height: 600), "the end is in sight")
        XCTAssertTrue(follower.measured(top: -1_000, bottom: 600, height: 450), "the composer grew")
        XCTAssertFalse(follower.measured(top: -950, bottom: 650, height: 450), "the person scrolls")
        XCTAssertFalse(follower.isFollowing)
    }

    func testAListThatCorrectsItsPositionIsNotThePersonScrolling() async {
        let follower = ChatScrollFollower()
        let start = ContinuousClock.now
        follower.measured(top: -1_000, bottom: 600, height: 600, byPerson: false, at: start)
        follower.follow(at: start)
        follower.measured(top: -1_200, bottom: 600, height: 600, byPerson: false, at: start)
        let soon = start + .milliseconds(100)
        XCTAssertTrue(follower.measured(top: -1_100, bottom: 700, height: 600, byPerson: false, at: soon))
        XCTAssertTrue(follower.isFollowing, "the list moved by itself")
        XCTAssertFalse(follower.measured(top: -1_050, bottom: 750, height: 600, byPerson: true, at: soon))
        XCTAssertFalse(follower.isFollowing, "a finger always wins, even while text arrives")

        follower.follow(at: start)
        follower.measured(top: -1_200, bottom: 600, height: 600, byPerson: false, at: start)
        let later = start + .seconds(5)
        XCTAssertFalse(follower.measured(top: -1_100, bottom: 700, height: 600, byPerson: false, at: later))
        XCTAssertFalse(follower.isFollowing, "nothing changed, so a tap on the status bar or a key moved it")
    }

    func testASlowDragStopsTheFollowingWhileAReplyGrows() async {
        let follower = ChatScrollFollower()
        var top: CGFloat = -1_000
        var length: CGFloat = 1_600
        follower.measured(top: top, bottom: top + length, height: 600)
        // 200 points a second for half a second, with new text in every third frame.
        for frame in 1...30 {
            top += 200 / 60
            if frame.isMultiple(of: 3) { length += 12 }
            follower.measured(top: top, bottom: top + length, height: 600, byPerson: true)
        }
        XCTAssertFalse(follower.isFollowing, "growing text does not hide that the person scrolls")
    }

    func testAskingForTheEndFollowsAgain() async {
        let follower = ChatScrollFollower()
        follower.measured(top: -500, bottom: 1000, height: 600)
        follower.measured(top: -300, bottom: 1200, height: 600)
        XCTAssertFalse(follower.isFollowing)
        follower.follow()
        follower.measured(top: -300, bottom: 1200, height: 600)
        XCTAssertTrue(follower.isFollowing)
    }
}

final class ChatComposerTests: ChatRuleTestCase {
    private func answer(_ content: String, _ delivery: ChatMessage.Delivery = .stored) -> ChatMessage {
        ChatMessage(id: "m1", role: .assistant, content: content, delivery: delivery)
    }

    func testSuggestionsFollowFixedRules() {
        XCTAssertEqual(ChatSuggestion.offered(isFresh: true, lastAnswer: nil).count, 4)
        XCTAssertEqual(ChatSuggestion.offered(isFresh: false, lastAnswer: answer("Short.")), [], "no suggestion is an answer too")
        XCTAssertEqual(ChatSuggestion.offered(isFresh: false, lastAnswer: answer("- a\n- b\n\nWhich one?")), [])
        XCTAssertEqual(ChatSuggestion.offered(isFresh: false, lastAnswer: answer("```\nx\n```")), [.explainCode])
        XCTAssertEqual(ChatSuggestion.offered(isFresh: false, lastAnswer: answer("- a", .stopped)), [])
        let rich = "|a|b|\n|-|-|\n|1|2|\n\n```\nx\n```\n\n- a\n\n" + String(repeating: "word ", count: 300)
        XCTAssertEqual(ChatSuggestion.offered(isFresh: false, lastAnswer: answer(rich)).count, 3)
    }

    func testAPickedSuggestionOnlyFillsAnEmptyComposer() async throws {
        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        XCTAssertFalse(chat.suggestions.isEmpty)
        let calls = transport.requests.count
        chat.stage("Plan my week")
        XCTAssertEqual(chat.draft, "Plan my week")
        XCTAssertTrue(chat.suggestions.isEmpty)
        chat.stage("Another")
        XCTAssertEqual(chat.draft, "Plan my week", "never over what is written")
        try await settle()
        XCTAssertEqual(transport.requests.count, calls, "nothing is asked or sent")
    }

    func testQuotingKeepsTheDraft() async throws {
        let store = try await chatStore()
        let chat = try XCTUnwrap(store.newConversation())
        chat.draft = "What about this?"
        chat.quote(answer("One\n\n/v1/files/a?ft=k"))
        XCTAssertEqual(chat.draft, "> One\n>\n> /v1/files/a\n\nWhat about this?")
        XCTAssertLessThan(ChatText.quoting(String(repeating: "a", count: 9000), above: "").count, 1100)
    }

    func testTextIsGatheredAndNothingIsLostAtTheEnd() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        chat.draft = "Go"
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        for part in ["Xin ", "chào ", "bạn"] { transport.feed(0, Self.frame("message.delta", #"{"delta":"\#(part)"}"#)) }
        transport.finish(0)
        try await until("ended") { chat.failure != nil }
        XCTAssertEqual(chat.transcript.messages.last?.content, "Xin chào bạn")
    }

    func testAReportHoldsOnlyWhatThePersonChose() async throws {
        let store = try await chatStore()
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.history([("m0", "user", "My salary is 10"), ("m1", "assistant", "Secret answer /v1/files/a?ft=k")]))
        await chat.open()
        var report = chat.report(on: try XCTUnwrap(chat.transcript.messages.last))
        let labels = AnswerReport.Labels(title: "Report", reason: "Reason", note: "Note", answer: "Answer", question: "Question", details: "Details")
        func text() -> String { report.text(labels: labels, reasonName: { $0.rawValue }, appVersion: "1.0") }

        XCTAssertFalse(report.isReady)
        report.reason = .harmful
        XCTAssertTrue(report.isReady)
        XCTAssertEqual(text(), "Report\n\nReason: harmful", "nothing of the chat unless it is chosen")
        report.includesAnswer = true
        XCTAssertEqual(text(), "Report\n\nReason: harmful\n\nAnswer:\nSecret answer /v1/files/a")
        report.includesQuestion = true
        report.includesDetails = true
        report.note = " Please look "
        XCTAssertTrue(text().contains("My salary is 10"))
        XCTAssertTrue(text().contains("message m1"))
        XCTAssertTrue(text().contains("Note:\nPlease look"))
    }
}
