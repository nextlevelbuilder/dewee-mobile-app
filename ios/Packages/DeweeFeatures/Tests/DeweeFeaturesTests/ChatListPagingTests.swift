@testable import DeweeFeatures
import Foundation
import XCTest

/// The chat list past its first page.
final class ChatListPagingTests: ChatRuleTestCase {
    private func page(_ keys: [String], total: Int) {
        let rows = keys.map {
            #"{"key":"agent:super-agent:app:direct:usr_synthetic_0001-\#($0)","agent_key":"super-agent","title":"\#($0)","updated_at":"","message_count":1}"#
        }
        transport.reply("/sessions", json: #"{"sessions":[\#(rows.joined(separator: ","))],"total":\#(total),"limit":50,"offset":0}"#)
    }

    private var offsets: [String] {
        transport.requests(to: "/sessions").compactMap { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value
        }
    }

    func testAShortListOffersNoMore() async throws {
        let store = try await chatStore()
        XCTAssertFalse(store.hasMoreSessions)
        await store.loadMoreSessions()
        XCTAssertEqual(offsets, ["0"])
    }

    func testOlderChatsAreReachableAndShownOnce() async throws {
        let store = try await chatStore()
        page(["a", "b"], total: 4)
        await store.refreshSessions()
        XCTAssertTrue(store.hasMoreSessions)
        page(["b", "c"], total: 4) // "b" moved down meanwhile
        await store.loadMoreSessions()
        XCTAssertEqual(store.sessions.map(\.title), ["a", "b", "c"])
        XCTAssertFalse(store.hasMoreSessions)
        XCTAssertEqual(offsets, ["0", "0", "2"])

        // After a reply the list is read as far as it was shown, not cut back to the first page.
        page(["c", "a"], total: 4)
        page(["b", "d"], total: 4)
        await store.refreshSessions()
        XCTAssertEqual(store.sessions.map(\.title), ["c", "a", "b", "d"])
        XCTAssertEqual(offsets.suffix(2), ["0", "2"])
    }

    func testAFailedPageKeepsTheListAndCanBeAskedForAgain() async throws {
        let store = try await chatStore()
        page(["a", "b"], total: 3)
        await store.refreshSessions()
        transport.reply("/sessions", status: 503, json: #"{"error":{"code":"unavailable","message":"Synthetic."}}"#)
        await store.loadMoreSessions()
        XCTAssertEqual(store.sessions.map(\.title), ["a", "b"])
        XCTAssertNotNil(store.listFailure)
        XCTAssertFalse(store.isLoadingMoreSessions)
        page(["c"], total: 3)
        await store.loadMoreSessions()
        XCTAssertEqual(store.sessions.map(\.title), ["a", "b", "c"])
        XCTAssertNil(store.listFailure)
    }

    func testALatePageOfAClosedWorkspaceIsDropped() async throws {
        let store = try await chatStore()
        page(["a", "b"], total: 3)
        await store.refreshSessions()
        transport.hold("/sessions")
        page(["c"], total: 3)
        let more = Task { await store.loadMoreSessions() }
        try await until("held") { self.transport.heldCount == 1 }
        store.close()
        transport.release()
        await more.value
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertFalse(store.hasMoreSessions)
    }
}
