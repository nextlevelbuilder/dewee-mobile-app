import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

@MainActor
final class TaskStopTests: XCTestCase {
    private let transport = RoutedTransport()
    private let one = "/tasks/\(WorkSamples.uuid)"

    private func live(_ status: String, _ changes: [String: Any] = [:]) {
        transport.set(one, ["task": WorkSamples.task(status: status, changes)])
    }

    private func store(role: WorkspaceRole = .owner, stop: CapabilityState = .on) throws -> TasksStore {
        TasksStore(try context(transport, role: role, work: ["task_stop": stop]), clock: { reviewTime })
    }

    func testStoppingIsConfirmedByTheServer() async throws {
        live("running")
        transport.set("/tasks", ["tasks": [WorkSamples.task(status: "running")], "has_more": false])
        transport.set("/stop", ["task": WorkSamples.task(status: "cancelled")])
        let store = try store()
        await store.refresh()
        let task = store.task(WorkSamples.uuid)
        await task.refresh()
        await task.decide(.stop)
        XCTAssertEqual(task.result?.outcome, .resolved)
        XCTAssertEqual(store.tasks.first?.state, .stopped, "the list shows it too")
        XCTAssertFalse(task.mayAnswer(.stop, at: reviewTime))
    }

    func testAnUnknownStopKeepsItsKeyAfterLeavingTheScreen() async throws {
        live("running")
        transport.fail("/stop", .networkConnectionLost)
        let store = try store()
        await store.task(WorkSamples.uuid).refresh()
        await store.task(WorkSamples.uuid).decide(.stop)
        XCTAssertEqual(store.task(WorkSamples.uuid).result?.outcome, .unknown)
        XCTAssertTrue(store.task(WorkSamples.uuid).canSendAgain)

        live("running", ["progress_percent": 80])
        transport.set("/stop", ["task": WorkSamples.task(status: "cancelled")])
        await store.task(WorkSamples.uuid).refresh()
        await store.task(WorkSamples.uuid).sendAgain()
        XCTAssertEqual(store.task(WorkSamples.uuid).result?.outcome, .resolved)
        XCTAssertEqual(transport.keys("/stop").count, 2)
        XCTAssertEqual(Set(transport.keys("/stop")).count, 1)
    }

    func testATaskThatFinishedFirstWasNotStopped() async throws {
        live("running")
        let task = try store().task(WorkSamples.uuid)
        await task.refresh()
        live("completed")
        await task.decide(.stop)
        XCTAssertEqual(task.result?.outcome, .resolvedElsewhere)
        XCTAssertTrue(transport.requests("/stop").isEmpty)
    }

    func testTheReasonStoppingIsClosedIsKnown() throws {
        let running = try workTask(status: "running")
        let states: [(WorkspaceRole, CapabilityState, StopAvailability)] = [
            (.owner, .on, .offered), (.owner, .scopeRequired, .closed(.scopeRequired)),
            (.owner, .unsupported, .closed(.unsupported)), (.admin, .unknown("later"), .closed(.unknown("later"))),
            (.owner, .forbidden, .hidden), (.member, .on, .hidden), (.unknown, .on, .hidden),
        ]
        for (role, state, availability) in states {
            let context = try context(transport, role: role, work: ["task_stop": state])
            XCTAssertEqual(context.stopAvailability(running), availability, "\(role) \(state)")
            XCTAssertEqual(context.stopAvailability(try workTask(status: "completed")), .hidden)
        }
        XCTAssertEqual(try context(transport).stopAvailability(running), .closed(.unsupported), "not reported")
    }

    func testAClosedStopIsNeverSent() async throws {
        live("running")
        let task = try store(stop: .scopeRequired).task(WorkSamples.uuid)
        await task.refresh()
        await task.decide(.stop)
        XCTAssertNil(task.result)
        XCTAssertTrue(transport.requests("/stop").isEmpty)
    }
}

@MainActor
final class TeamTasksStoreTests: XCTestCase {
    private let transport = RoutedTransport()
    private let team = "11111111-1111-4111-8111-111111111111"
    private let other = "22222222-2222-4222-8222-222222222222"
    private var one: String { "\(team)/tasks/\(WorkSamples.uuid)" }

    override func setUp() async throws {
        transport.set("/teams", ["teams": [["id": team, "name": "Writers"], ["id": other, "name": "Editors"]]])
        transport.set("\(team)/tasks", ["tasks": [WorkSamples.task(status: "in_review")], "has_more": false])
        transport.set("\(other)/tasks", ["tasks": [WorkSamples.task(status: "in_progress", ["id": "b"])], "has_more": false])
        transport.set(one, ["task": WorkSamples.task(status: "in_review")])
    }

    private func store(role: WorkspaceRole = .admin, teams: CapabilityState = .on) throws -> TeamTasksStore {
        TeamTasksStore(try context(transport, role: role, work: ["teams": teams]), clock: { reviewTime })
    }

    func testStartsWithWhatWaitsForAReview() async throws {
        let store = try store()
        await store.refresh()
        XCTAssertEqual(store.teams.map(\.name), ["Writers", "Editors"])
        XCTAssertEqual(store.teamID, team)
        XCTAssertEqual(store.tasks.map(\.status), [.inReview])
        XCTAssertTrue(try XCTUnwrap(transport.requests("/tasks").last?.url?.query).contains("filter=in_review"))

        await store.choose(filter: .all)
        await store.choose(team: other)
        XCTAssertEqual(store.tasks.map(\.id), ["b"])
        XCTAssertTrue(try XCTUnwrap(transport.requests("\(other)/tasks").last?.url?.query).contains("filter=all"))
        await store.refresh()
        XCTAssertEqual(store.teamID, other, "a refresh keeps the choice")
    }

    func testALateAnswerForAnotherTeamIsDropped() async throws {
        let store = try store()
        await store.refresh()
        transport.hold("\(team)/tasks")
        let late = Task { await store.refresh() }
        try await eventually("the first team") { transport.waiting("\(team)/tasks") == 1 }
        await store.choose(team: other)
        transport.release("\(team)/tasks")
        await late.value
        XCTAssertEqual(store.tasks.map(\.id), ["b"])
    }

    func testClosedTeamsAreNotRead() async throws {
        for state in [CapabilityState.unsupported, .forbidden, .scopeRequired, .unknown("later")] {
            let store = try store(teams: state)
            await store.refresh()
            XCTAssertEqual(store.closedState, state)
        }
        XCTAssertTrue(transport.requests("/teams").isEmpty)
    }

    func testAFailedReadKeepsTasksUntilAccessEnds() async throws {
        let store = try store()
        await store.refresh()
        transport.fail("/teams", .notConnectedToInternet)
        await store.refresh()
        XCTAssertEqual(store.tasks.count, 1)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        transport.set("/teams", status: 403, WorkSamples.error("forbidden"))
        await store.refresh()
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertTrue(store.teams.isEmpty)
    }

    func testApprovingCompletesAndRejectingCancels() async throws {
        let store = try store()
        await store.refresh()
        var review = store.review(team: team, task: WorkSamples.uuid)
        await review.refresh()
        transport.set("/approve", ["task": WorkSamples.task(status: "completed")])
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(store.tasks.first?.status, .completed)

        review = try self.store().review(team: team, task: WorkSamples.uuid)
        await review.refresh()
        transport.set("/reject", ["task": WorkSamples.task(status: "cancelled")])
        await review.decide(.reject(reason: "Missing sources"))
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(try transport.body("/reject")["reason"] as? String, "Missing sources")
    }

    func testATaskThatLeftReviewIsNotReviewed() async throws {
        let review = try store().review(team: team, task: WorkSamples.uuid)
        await review.refresh()
        transport.set(one, ["task": WorkSamples.task(status: "in_progress")])
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .withdrawn)
        XCTAssertTrue(transport.requests("/approve").isEmpty)
    }

    func testARefusedReviewKeepsItsReason() async throws {
        let review = try store().review(team: team, task: WorkSamples.uuid)
        await review.refresh()
        transport.set("/reject", status: 409, WorkSamples.error("conflict", reason: "retry_budget_exhausted"))
        await review.decide(.reject(reason: "Again"))
        XCTAssertEqual(review.result?.outcome, .refused(.conflict, reason: "retry_budget_exhausted"))
        XCTAssertNotNil(review.result?.requestID)
    }

    func testAnUnknownReviewIsSentAgainWithTheSameKey() async throws {
        let review = try store().review(team: team, task: WorkSamples.uuid)
        await review.refresh()
        transport.fail("/approve", .timedOut)
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .unknown)
        transport.set("/approve", ["task": WorkSamples.task(status: "completed")])
        await review.sendAgain()
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(Set(transport.keys("/approve")).count, 1)
    }

    func testOnlyOwnersAndAdminsReview() async throws {
        for role in [WorkspaceRole.member, .operatorRole, .viewer, .unknown] {
            let review = try store(role: role).review(team: team, task: WorkSamples.uuid)
            await review.refresh()
            XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime), "\(role)")
            XCTAssertFalse(review.mayAnswer(.reject(reason: "no"), at: reviewTime), "\(role)")
        }
    }
}
