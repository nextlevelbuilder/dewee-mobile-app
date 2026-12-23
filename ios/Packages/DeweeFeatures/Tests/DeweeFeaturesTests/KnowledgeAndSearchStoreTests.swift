import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class KnowledgeAndSearchStoreTests: XCTestCase {
    private let documents = "GET knowledge/documents"
    private let findDocuments = "POST knowledge/search"
    private let find = "POST ws1/search"

    private func page(_ ids: [String], next: String? = nil) -> QueuedTransport.Answer {
        .json(200, ["documents": ids.map { ["id": $0, "title": $0] }, "next_cursor": next as Any? ?? NSNull()])
    }

    // MARK: Documents

    func testPagesAreAddedWithoutRepeatingADocument() async throws {
        let transport = QueuedTransport()
        transport.on(documents, page(["d1", "d2"], next: "n"), page(["d2", "d3"]))
        let store = KnowledgeStore(try workspace(transport))
        await store.refresh()
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.documents.map(\.id), ["d1", "d2", "d3"])
        XCTAssertFalse(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(transport.requests(documents).count, 2)
        XCTAssertEqual(transport.requests(documents)[1].queryValue("cursor"), "n")
    }

    func testACursorThatDoesNotMoveEndsTheList() async throws {
        let transport = QueuedTransport()
        transport.on(documents, page(["d1"], next: "n"))
        let store = KnowledgeStore(try workspace(transport))
        await store.refresh()
        await store.loadMore()
        XCTAssertFalse(store.hasMore)
    }

    func testAnEarlierFiltersAnswerIsDropped() async throws {
        let transport = QueuedTransport()
        transport.on(documents, page(["old"]), page(["team"]))
        transport.hold(documents)
        let store = KnowledgeStore(try workspace(transport))
        let first = Task { await store.refresh() }
        try await eventually("the first request") { transport.isWaiting }
        let second = Task { await store.show(.team) }
        try await eventually("the second request") { transport.requests(self.documents).count == 2 }
        transport.release()
        await first.value
        await second.value
        XCTAssertEqual(store.documents.map(\.id), ["team"])
        XCTAssertEqual(store.filter, .team)
        XCTAssertFalse(store.isLoadingMore)
    }

    func testAFailedPageKeepsTheListAndLostAccessClearsIt() async throws {
        let transport = QueuedTransport()
        transport.on(documents, page(["d1"], next: "n"), .fail(.notConnectedToInternet), .json(403, refusal("forbidden")))
        let store = KnowledgeStore(try workspace(transport))
        await store.refresh()
        await store.loadMore()
        XCTAssertEqual(store.documents.count, 1)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        XCTAssertTrue(store.hasMore)
        await store.refresh()
        XCTAssertTrue(store.documents.isEmpty)
        guard case .failed(let failure) = store.phase else { return XCTFail("\(store.phase)") }
        XCTAssertEqual(failure.kind, .denied)
    }

    func testDocumentSearchChecksTheQueryAndDropsStaleAnswers() async throws {
        let transport = QueuedTransport()
        transport.on(findDocuments, .json(200, ["results": [
            ["document": ["id": "d1", "title": "A"], "score": 1], ["document": ["id": "d1", "title": "A"], "score": 0.5],
            ["document": ["title": "no id"], "score": 0.1],
        ]]))
        let store = KnowledgeStore(try workspace(transport))
        await store.find("   ")
        XCTAssertEqual(store.search, .idle)
        await store.find(String(repeating: "a", count: 501))
        XCTAssertEqual(store.search, .tooLong)
        XCTAssertTrue(transport.requests(findDocuments).isEmpty)
        await store.find(" price ")
        guard case .found(let found, hasUnreadable: true) = store.search else { return XCTFail("\(store.search)") }
        XCTAssertEqual(found.map(\.id), ["d1"])
        XCTAssertFalse(store.mayHaveMoreMatches)
        XCTAssertEqual(transport.requests(findDocuments).first?.jsonBody["query"] as? String, "price")

        transport.hold(findDocuments)
        let work = Task { await store.find("other") }
        try await eventually("the request") { transport.isWaiting }
        XCTAssertEqual(store.search, .searching)
        await store.find("")
        transport.release()
        await work.value
        XCTAssertEqual(store.search, .idle)
    }

    // MARK: Workspace search

    private func section(
        _ scope: String, _ results: [[String: Any]] = [], status: String = "ok", next: String? = nil
    ) -> [String: Any] {
        ["scope": scope, "status": status, "total": results.count, "total_capped": false,
         "next_cursor": next as Any? ?? NSNull(), "results": results]
    }

    private func hit(_ id: String, _ kind: String, open: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "kind": kind, "title": [["text": id, "match": true]], "open": open]
    }

    func testTheQueryIsCheckedBeforeAnythingIsSent() async throws {
        let transport = QueuedTransport()
        let store = WorkspaceSearchStore(try workspace(transport))
        await store.find(" ")
        XCTAssertEqual(store.phase, .idle)
        await store.find(" a ")
        XCTAssertEqual(store.phase, .tooShort)
        await store.find(String(repeating: "a", count: 201))
        XCTAssertEqual(store.phase, .tooLong)
        XCTAssertTrue(transport.requests(find).isEmpty)
    }

    func testEachSectionKeepsItsOwnState() async throws {
        let transport = QueuedTransport()
        transport.on(find, .json(200, ["sections": [
            section("tasks", [hit("t1", "task"), hit("t1", "task")]), section("knowledge", status: "error"),
            section("agents", status: "forbidden"),
        ]]))
        let store = WorkspaceSearchStore(try workspace(transport))
        await store.find("price")
        XCTAssertEqual(store.phase, .found)
        XCTAssertEqual(store.sections.map(\.scope), [.knowledge, .tasks, .agents])
        XCTAssertEqual(store.sections[1].results.map(\.id), ["t1"])
        XCTAssertFalse(store.foundNothing)
        await store.find("price")
        XCTAssertEqual(transport.requests(find).count, 1)
    }

    func testNothingFoundIsSaidOnlyWhenNoSectionFailed() async throws {
        let transport = QueuedTransport()
        transport.on(find, .json(200, ["sections": [section("tasks"), section("agents", status: "forbidden")]]),
                     .json(200, ["sections": [section("tasks"), section("agents", status: "dreaming")]]),
                     .json(200, ["sections": [section("agents", status: "forbidden")]]))
        let store = WorkspaceSearchStore(try workspace(transport))
        await store.find("one")
        XCTAssertTrue(store.foundNothing)
        await store.find("two")
        XCTAssertFalse(store.foundNothing)
        await store.find("three")
        XCTAssertFalse(store.foundNothing)
    }

    func testMoreOfOneSectionIsAddedToItAlone() async throws {
        let transport = QueuedTransport()
        transport.on(find, .json(200, ["sections": [section("tasks", [hit("t1", "task")], next: "n"), section("agents", [hit("a1", "agent")], next: "m")]]),
                     .fail(.timedOut), .json(200, ["sections": [section("tasks", [hit("t1", "task"), hit("t2", "task")])]]))
        let store = WorkspaceSearchStore(try workspace(transport))
        await store.find("price")
        await store.loadMore(.tasks)
        XCTAssertEqual(store.sections[0].moreFailure?.kind, .offline)
        XCTAssertEqual(store.sections[0].results.count, 1)
        await store.loadMore(.tasks)
        XCTAssertNil(store.sections[0].moreFailure)
        XCTAssertEqual(store.sections[0].results.map(\.id), ["t1", "t2"])
        XCTAssertNil(store.sections[0].nextCursor)
        XCTAssertEqual(store.sections[1].nextCursor, "m")
        let body = try XCTUnwrap(transport.requests(find).last?.jsonBody)
        XCTAssertEqual(body["scopes"] as? [String], ["tasks"])
        XCTAssertEqual(body["cursor"] as? String, "n")
    }

    func testALateAnswerNeverReplacesANewerQueryOrAClosedSearch() async throws {
        let transport = QueuedTransport()
        transport.on(find, .json(200, ["sections": [section("tasks", [hit("t1", "task")])]]))
        transport.hold(find)
        let store = WorkspaceSearchStore(try workspace(transport))
        let work = Task { await store.find("price") }
        try await eventually("the request") { transport.isWaiting }
        await store.find("p")
        transport.release()
        await work.value
        XCTAssertEqual(store.phase, .tooShort)
        XCTAssertTrue(store.sections.isEmpty)
        await store.find("price")
        store.close()
        XCTAssertTrue(store.sections.isEmpty)
        XCTAssertEqual(store.phase, .idle)
    }

    func testResultsStayWhileTheyCannotBeReadAgainAndGoWhenAccessEnds() async throws {
        let transport = QueuedTransport()
        transport.on(find, .json(200, ["sections": [section("tasks", [hit("t1", "task")])]]),
                     .fail(.notConnectedToInternet), .json(401, refusal("unauthorized")))
        let store = WorkspaceSearchStore(try workspace(transport))
        await store.find("price")
        await store.refresh()
        XCTAssertEqual(store.sections.count, 1)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        await store.refresh()
        XCTAssertTrue(store.sections.isEmpty)
        guard case .failed = store.phase else { return XCTFail("\(store.phase)") }
    }

    func testAResultLeadsOnlyWhereThisAppHasAScreen() throws {
        func destination(_ kind: String, _ open: [String: Any] = [:]) throws -> SearchDestination? {
            let data = try JSONSerialization.data(withJSONObject: ["sections": [section("tasks", [hit("x", kind, open: open)])]])
            return try JSONDecoder().decode(WorkspaceSearchResults.self, from: data).sections[0].results[0].destination
        }
        XCTAssertEqual(try destination("knowledge_document"), .document(id: "x"))
        XCTAssertEqual(try destination("task"), .route(.task(id: "x")))
        XCTAssertEqual(try destination("agent", ["agent_key": "mia"]), .route(.agent(key: "mia")))
        XCTAssertNil(try destination("agent"))
        XCTAssertEqual(try destination("team_task", ["team_id": "t"]), .teamTask(team: "t", id: "x"))
        XCTAssertNil(try destination("team_task"))
        XCTAssertNil(try destination("planet"))
    }
}
