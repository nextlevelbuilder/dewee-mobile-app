import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

@MainActor
final class InboxStoreTests: XCTestCase {
    private let transport = RoutedTransport()
    /// Before the deadline of the synthetic approval.
    private let now = Date(timeIntervalSince1970: 1_766_484_100)

    private func approvals(_ rows: [[String: Any]], total: Int? = nil) {
        transport.set("/approvals", ["approvals": rows, "total": total ?? rows.count, "contract_version": "1"])
    }

    private func interactions(_ rows: [[String: Any]]) {
        transport.set("/interactions", ["cases": rows, "truncated": false])
    }

    func testListsWhatNeedsThePersonAndLeavesOutMirrors() async throws {
        approvals([WorkSamples.approval()])
        interactions([
            WorkSamples.interactionCase(["id": "mirror", "action_kind": "exec.command"]),
            WorkSamples.interactionCase(["id": "mine"]),
            WorkSamples.interactionCase(["id": "theirs", "can_decide": false]),
        ])
        let store = InboxStore(try context(transport))
        await store.refresh()
        XCTAssertEqual(store.needsMe(at: now).map(\.id), ["approval:ap-1", "interaction:mine"])
        XCTAssertEqual(store.waitingOnOthers(at: now).map(\.id), ["interaction:theirs"])
        XCTAssertTrue(store.isComplete)
        XCTAssertEqual(
            store.needsMe(at: Date(timeIntervalSince1970: 1_766_484_601)).map(\.id), ["interaction:mine"],
            "an approval past its deadline waits for nobody")
    }

    func testOnlyOwnersAndAdminsAskForTheWholeWorkspace() async throws {
        approvals([])
        interactions([])
        for (role, scope) in [(WorkspaceRole.admin, "workspace"), (.member, "mine"), (.unknown, "mine")] {
            await InboxStore(try context(transport, role: role)).refresh()
            let query = try XCTUnwrap(transport.requests("/approvals").last?.url?.query)
            XCTAssertTrue(query.contains("scope=\(scope)"), "\(role): \(query)")
        }
    }

    func testAnEmptyListIsNotCalledDoneWhenPartOfItCouldNotBeRead() async throws {
        approvals([])
        transport.set("/interactions", status: 503, WorkSamples.error("runtime_unavailable"))
        let store = InboxStore(try context(transport))
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertNotNil(store.staleFailure?.requestID)
        XCTAssertFalse(store.isComplete)

        interactions([])
        approvals([], total: 3)
        await store.refresh()
        XCTAssertFalse(store.isComplete, "the server holds more than it sent")
    }

    func testAServerWithoutQuestionsStillHasACompleteInbox() async throws {
        approvals([])
        transport.set("/interactions", status: 404, WorkSamples.error("not_found"))
        let store = InboxStore(try context(transport))
        await store.refresh()
        XCTAssertTrue(store.isComplete)

        transport.set("/interactions", status: 403, WorkSamples.error("forbidden"))
        await store.refresh()
        XCTAssertFalse(store.isComplete, "a refusal is not the same as not having them")
    }

    func testAFailedRefreshKeepsRowsUntilAccessEnds() async throws {
        approvals([WorkSamples.approval()])
        interactions([])
        let store = InboxStore(try context(transport))
        await store.refresh()
        transport.fail("/approvals", .notConnectedToInternet)
        transport.fail("/interactions", .notConnectedToInternet)
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        XCTAssertEqual(store.needsMe(at: now).count, 1)

        transport.set("/approvals", status: 403, WorkSamples.error("forbidden"))
        transport.set("/interactions", status: 403, WorkSamples.error("forbidden"))
        await store.refresh()
        guard case .failed(let failure) = store.phase else { return XCTFail("got \(store.phase)") }
        XCTAssertEqual(failure.kind, .denied)
        XCTAssertTrue(store.needsMe(at: now).isEmpty)
    }

    func testAnAnswerAfterCloseIsDropped() async throws {
        approvals([WorkSamples.approval()])
        interactions([])
        let store = InboxStore(try context(transport))
        transport.hold("/approvals")
        let read = Task { await store.refresh() }
        try await eventually("the read") { transport.waiting("/approvals") == 1 }
        store.close()
        transport.release("/approvals")
        await read.value
        XCTAssertEqual(store.phase, .loading)
        XCTAssertTrue(store.needsMe(at: now).isEmpty)
    }
}

@MainActor
final class TasksStoreTests: XCTestCase {
    private let transport = RoutedTransport()

    private func page(_ ids: [String], hasMore: Bool) {
        transport.set("/tasks", ["tasks": ids.map { WorkSamples.task(status: "running", ["id": $0]) }, "has_more": hasMore])
    }

    func testReadsOwnTasksPageByPageWithoutRepeatingRows() async throws {
        page(["a", "b"], hasMore: true)
        let store = TasksStore(try context(transport))
        await store.refresh()
        XCTAssertEqual(store.tasks.map(\.id), ["a", "b"])
        page(["b", "c"], hasMore: false)
        await store.loadMore()
        XCTAssertEqual(store.tasks.map(\.id), ["a", "b", "c"])
        XCTAssertFalse(store.hasMore)
        await store.loadMore()

        let queries = transport.requests("/tasks").map { $0.url?.query ?? "" }
        XCTAssertEqual(queries.count, 2, "nothing is asked past the last page")
        XCTAssertTrue(queries.allSatisfy { $0.contains("mine=true") })
        XCTAssertTrue(queries[1].contains("offset=2"))
    }

    func testAFailedRefreshKeepsTasksAndTheFirstFailureIsShownWhole() async throws {
        transport.set("/tasks", status: 503, WorkSamples.error("runtime_unavailable"))
        let store = TasksStore(try context(transport))
        await store.refresh()
        guard case .failed(let failure) = store.phase else { return XCTFail("got \(store.phase)") }
        XCTAssertEqual(failure.kind, .unavailable)

        page(["a"], hasMore: false)
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        transport.fail("/tasks", .notConnectedToInternet)
        await store.refresh()
        XCTAssertEqual(store.tasks.count, 1)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
    }

    func testALatePageDoesNotJoinARefreshedList() async throws {
        page(["a"], hasMore: true)
        let store = TasksStore(try context(transport))
        await store.refresh()
        page(["old"], hasMore: false)
        transport.hold("/tasks")
        let more = Task { await store.loadMore() }
        try await eventually("the next page") { transport.waiting("/tasks") == 1 }
        page(["new"], hasMore: true)
        let refresh = Task { await store.refresh() }
        try await eventually("the refresh") { transport.waiting("/tasks") == 2 }
        transport.release("/tasks")
        await more.value
        await refresh.value
        XCTAssertEqual(store.tasks.map(\.id), ["new"])
        XCTAssertFalse(store.isLoadingMore)
    }

    func testATaskThatIsGoneLeavesTheScreen() async throws {
        let route = "/tasks/\(WorkSamples.uuid)"
        transport.set(route, ["task": WorkSamples.task(status: "running")])
        let read = TasksStore(try context(transport)).task(WorkSamples.uuid)
        await read.refresh()
        XCTAssertEqual(read.subject?.status, .running)
        transport.fail(route, .timedOut)
        await read.refresh()
        XCTAssertNotNil(read.subject, "a dropped connection hides nothing")
        XCTAssertNotNil(read.failure)
        transport.set(route, status: 404, WorkSamples.error("not_found"))
        await read.refresh()
        XCTAssertNil(read.subject)
        XCTAssertEqual(read.failure?.kind, .notFound)
    }
}

final class LoadFailureTests: XCTestCase {
    func testARouteKnowsItsTab() {
        XCTAssertEqual(AppRoute.chat(sessionKey: "s").tab, .chats)
        XCTAssertEqual(AppRoute.agent(key: "helper").tab, .chats)
        XCTAssertEqual(AppRoute.run(id: "r").tab, .tasks)
    }
}
