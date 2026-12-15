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
}
