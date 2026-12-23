import DeweeCore
import XCTest

final class ChatDraftStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("chat-drafts-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var file: URL { directory.appendingPathComponent("drafts.json") }

    func testDraftsArePerChatAndSurviveRelaunch() {
        let a = ChatDraftStore.key(workspaceID: "ws1", chat: "session-a")
        let b = ChatDraftStore.key(workspaceID: "ws1", chat: "session-b")
        let store = ChatDraftStore(fileURL: file)
        store.setDraft("Draft for A", for: a)
        store.setDraft("Bản nháp cho B", for: b)
        XCTAssertEqual(store.draft(for: a), "Draft for A")

        let relaunched = ChatDraftStore(fileURL: file)
        XCTAssertEqual(relaunched.draft(for: a), "Draft for A")
        XCTAssertEqual(relaunched.draft(for: b), "Bản nháp cho B")
        XCTAssertEqual(relaunched.draft(for: ChatDraftStore.key(workspaceID: "ws2", chat: "session-a")), "", "workspaces never share drafts")
    }

    func testBlankDraftIsRemoved() {
        let key = ChatDraftStore.key(workspaceID: "ws1", chat: "s")
        let store = ChatDraftStore(fileURL: file)
        store.setDraft("text", for: key)
        store.setDraft("  \n", for: key)
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: key), "")
    }

    func testMoveAndRemoveWhere() {
        let store = ChatDraftStore(fileURL: file)
        let pending = ChatDraftStore.key(workspaceID: "ws1", chat: "new-1")
        let named = ChatDraftStore.key(workspaceID: "ws1", chat: "session-1")
        store.setDraft("follow-up", for: pending)
        store.moveDraft(from: pending, to: named)
        XCTAssertEqual(store.draft(for: pending), "")
        XCTAssertEqual(store.draft(for: named), "follow-up")

        store.setDraft("unsent", for: ChatDraftStore.key(workspaceID: "ws1", chat: "new"))
        store.removeAll { $0.hasSuffix("\u{1F}new") }
        let reloaded = ChatDraftStore(fileURL: file)
        XCTAssertEqual(reloaded.draft(for: ChatDraftStore.key(workspaceID: "ws1", chat: "new")), "")
        XCTAssertEqual(reloaded.draft(for: named), "follow-up")
    }

    func testInMemoryStoreWritesNothing() {
        let store = ChatDraftStore(fileURL: nil)
        store.setDraft("x", for: "k")
        XCTAssertEqual(store.draft(for: "k"), "x")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testKeysWithPrefixListOneWorkspaceSortedAndSurviveRelaunch() {
        let store = ChatDraftStore(fileURL: file)
        store.setDraft("second", for: ChatDraftStore.key(workspaceID: "ws1", chat: "new-b"))
        store.setDraft("first", for: ChatDraftStore.key(workspaceID: "ws1", chat: "new-a"))
        store.setDraft("other workspace", for: ChatDraftStore.key(workspaceID: "ws2", chat: "new-c"))
        store.setDraft("  ", for: ChatDraftStore.key(workspaceID: "ws1", chat: "new-blank"))

        let prefix = ChatDraftStore.key(workspaceID: "ws1", chat: "")
        let expected = [ChatDraftStore.key(workspaceID: "ws1", chat: "new-a"), ChatDraftStore.key(workspaceID: "ws1", chat: "new-b")]
        XCTAssertEqual(store.keys(withPrefix: prefix), expected, "only this workspace's non-blank drafts, in a stable order")
        XCTAssertEqual(ChatDraftStore(fileURL: file).keys(withPrefix: prefix), expected)
    }

    func testASentMessageTakesTheDraftsPlaceUntilItEnds() throws {
        let slot = ChatDraftStore.key(workspaceID: "ws1", chat: "session-a")
        let turn = SentTurn(text: "Xin chào", messagesBefore: 3)
        let store = ChatDraftStore(fileURL: file)
        store.setDraft("Xin chào", for: slot)
        store.setSentTurns([turn], for: slot, draft: "")
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot), [turn])
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: slot), "")

        store.setSentTurns([], for: slot, draft: "Xin chào")
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot), [])
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: slot), "Xin chào")

        store.setSentTurns([turn, SentTurn(text: "Xin lỗi", messagesBefore: 3, standing: .notSent)], for: slot, draft: "")
        store.removeAll { _ in true }
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing typed stays on disk")
    }

    func testASentMessageMovesAndIsListedUnderItsChat() {
        let pending = ChatDraftStore.key(workspaceID: "ws1", chat: "new-1")
        let named = ChatDraftStore.key(workspaceID: "ws1", chat: "session-1")
        let prefix = ChatDraftStore.key(workspaceID: "ws1", chat: "")
        let turn = SentTurn(text: "First", messagesBefore: 0)
        let store = ChatDraftStore(fileURL: file)
        store.setSentTurns([turn], for: pending, draft: "")
        XCTAssertEqual(store.keys(withPrefix: prefix), [pending], "a chat with only a sent message is found")
        store.setDraft("Next", for: pending)
        XCTAssertEqual(store.keys(withPrefix: prefix), [pending], "and listed once")

        store.moveDraft(from: pending, to: named)
        let reloaded = ChatDraftStore(fileURL: file)
        XCTAssertEqual(reloaded.keys(withPrefix: prefix), [named])
        XCTAssertEqual(reloaded.sentTurns(for: named), [turn])
        XCTAssertEqual(reloaded.draft(for: named), "Next")

        store.removeAll { $0 == named }
        XCTAssertEqual(store.sentTurns(for: named), [], "a rule about a chat covers its sent message")
    }

    func testAMoveReplacesNoDraft() {
        let pending = ChatDraftStore.key(workspaceID: "ws1", chat: "new-1")
        let named = ChatDraftStore.key(workspaceID: "ws1", chat: "session-1")
        let store = ChatDraftStore(fileURL: file)
        store.setDraft("There", for: named)
        store.moveDraft(from: pending, to: named)
        XCTAssertEqual(store.draft(for: named), "There")
        store.setDraft("Here", for: pending)
        store.moveDraft(from: pending, to: named)
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: named), "Here\n\nThere")
        store.setDraft("Here\n\nThere", for: pending)
        store.moveDraft(from: pending, to: named)
        XCTAssertEqual(store.draft(for: named), "Here\n\nThere", "the same text is kept once")
    }

    func testEverySentMessageIsKeptInOrder() {
        let slot = ChatDraftStore.key(workspaceID: "ws1", chat: "session-a")
        let other = ChatDraftStore.key(workspaceID: "ws1", chat: "session-b")
        let turns = [
            SentTurn(text: "One", messagesBefore: 0, sameTextSent: 1), SentTurn(text: "Two", messagesBefore: 1, standing: .notSent),
            SentTurn(text: "Three", messagesBefore: 1, standing: .unnamed),
        ]
        let store = ChatDraftStore(fileURL: file)
        store.setSentTurns(turns, for: slot, draft: "Four")
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot), turns)
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: slot), "Four")

        let earlier = SentTurn(text: "Zero", messagesBefore: 0)
        store.setSentTurns([earlier], for: other, draft: "")
        store.moveDraft(from: slot, to: other)
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: other), [earlier] + turns, "a move replaces no message")
        XCTAssertEqual(store.sentTurns(for: slot), [])
    }

    func testTheSingleMessageOfAnEarlierBuildStillLoads() throws {
        let slot = ChatDraftStore.key(workspaceID: "ws1", chat: "session-a")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (neverLeft, standing) in [(false, SentTurn.Standing.undecided), (true, .notSent)] {
            let saved = #"{"text":"Kept","messagesBefore":3,"neverLeft":\#(neverLeft)}"#
            try JSONEncoder().encode([slot: "Next", slot + "\u{1F}sent": saved]).write(to: file)
            let store = ChatDraftStore(fileURL: file)
            XCTAssertEqual(store.draft(for: slot), "Next")
            let turn = try XCTUnwrap(store.sentTurns(for: slot).first)
            XCTAssertEqual([turn.text, "\(turn.messagesBefore)", turn.standing.rawValue], ["Kept", "3", standing.rawValue])

            store.setSentTurns([turn, SentTurn(text: "Later", messagesBefore: 3)], for: slot, draft: "Next")
            XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot).map(\.text), ["Kept", "Later"])
        }
    }

    func testAListWithoutCommonStartsStillLoads() throws {
        let key = ChatDraftStore.key(workspaceID: "ws1", chat: "session-1")
        let list = #"[{"id":"a","text":"First","messagesBefore":2,"sameTextSent":1,"standing":"undecided"},{"id":"b","text":"Second","messagesBefore":2,"sameTextSent":0,"standing":"notSent"}]"#
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode([key: "Typed", key + "\u{1F}sent": list]).write(to: file)
        let store = ChatDraftStore(fileURL: file)
        XCTAssertEqual(store.draft(for: key), "Typed")
        XCTAssertEqual(store.sentTurns(for: key), [
            SentTurn(id: "a", text: "First", messagesBefore: 2, sameTextSent: 1),
            SentTurn(id: "b", text: "Second", messagesBefore: 2, standing: .notSent),
        ])
    }

    func testAStandingOfALaterBuildIsLeftToHistory() throws {
        let saved = #"{"id":"a","text":"Kept","messagesBefore":0,"standing":"later"}"#
        XCTAssertEqual(try JSONDecoder().decode(SentTurn.self, from: Data(saved.utf8)).standing, .undecided)
    }

    /// Complete file protection makes the file unreadable while the device is locked. A directory in its
    /// place fails to read in the same way.
    func testAFileThatCannotBeReadYetIsNotWrittenOver() throws {
        let slot = ChatDraftStore.key(workspaceID: "ws1", chat: "session-a")
        let other = ChatDraftStore.key(workspaceID: "ws1", chat: "session-b")
        let turn = SentTurn(text: "Kept", messagesBefore: 0)
        ChatDraftStore(fileURL: file).setSentTurns([turn], for: slot, draft: "")
        let aside = directory.appendingPathComponent("aside.json")
        try FileManager.default.moveItem(at: file, to: aside)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)

        let store = ChatDraftStore(fileURL: file)
        store.setDraft("Meanwhile", for: other)
        XCTAssertEqual(store.sentTurns(for: slot), [])
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        XCTAssertEqual(store.sentTurns(for: slot), [turn], "read as soon as it can be")
        store.setDraft("Later", for: other)
        XCTAssertEqual(ChatDraftStore(fileURL: file).sentTurns(for: slot), [turn])
        XCTAssertEqual(ChatDraftStore(fileURL: file).draft(for: other), "Later")
    }

    func testRemovingEverythingRemovesAFileThatCannotBeRead() throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let store = ChatDraftStore(fileURL: file)
        store.removeAll { _ in true }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
