import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// Before the deadline of the synthetic approval.
let reviewTime = Date(timeIntervalSince1970: 1_766_484_100)

extension RoutedTransport {
    /// What each request to `route` carried as its idempotency key.
    func keys(_ route: String) -> [String] {
        requests(route).compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }
    }

    func body(_ route: String) throws -> [String: Any] {
        let data = try XCTUnwrap(requests(route).last?.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
final class ApprovalReviewTests: XCTestCase {
    private let transport = RoutedTransport()
    private let one = "/approvals/ap-1"

    private func live(_ changes: [String: Any] = [:]) {
        transport.set(one, ["approval": WorkSamples.approval(changes)])
    }

    private func store(role: WorkspaceRole = .owner, isCurrent: @escaping @Sendable () async -> Bool = { true }) throws -> InboxStore {
        InboxStore(try context(transport, role: role, isCurrent: isCurrent), clock: { reviewTime })
    }

    private func opened(_ store: InboxStore) async -> ApprovalReview {
        let review = store.review(approval: "ap-1")
        await review.refresh()
        return review
    }

    /// Changes the live approval after it was read again and before the write is answered.
    private func decide(
        _ review: ApprovalReview, _ answer: ApprovalAnswer, thenLive changes: [String: Any]
    ) async throws {
        let route = answer == .approve ? "/approve" : "/deny"
        transport.hold(route)
        let task = Task { await review.decide(answer) }
        try await eventually("the write") { transport.waiting(route) == 1 }
        live(changes)
        transport.release(route)
        await task.value
    }

    func testReadsAgainAndSendsTheHashThatWasRead() async throws {
        live()
        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved", "display_state": "running"])])
        let review = await opened(try store())
        await review.decide(.approve)
        XCTAssertEqual(review.result, DecisionResult(outcome: .resolved))
        XCTAssertEqual(review.subject?.progress, .running)
        XCTAssertEqual(transport.requests(one).count, 2, "read once to show and once right before deciding")
        let body = try transport.body("/approve")
        XCTAssertEqual(body["command_hash"] as? String, "sha256:abc")
        XCTAssertNil(body["confirm_unknown_outcome"])
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
    }

    func testDenySendsItsReason() async throws {
        live()
        transport.set("/deny", ["approval": WorkSamples.approval(["status": "denied", "decision_reason": "Wrong folder"])])
        let review = await opened(try store())
        await review.decide(.deny(reason: "Wrong folder"))
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(try transport.body("/deny")["reason"] as? String, "Wrong folder")
    }

    func testAReasonIsTrimmedAndBounded() {
        XCTAssertNil(DecisionText.prepared(" \n ", limit: 10))
        XCTAssertNil(DecisionText.prepared("12345678901", limit: 10))
        XCTAssertEqual(DecisionText.prepared(" no \n", limit: 10), "no")
    }

    func testACommandThatChangedMeanwhileIsNotDecidedAndIsShownOnlyWhenAsked() async throws {
        live()
        let review = await opened(try store())
        live(["command": "rm -r /", "command_hash": "sha256:new"])
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .changed)
        XCTAssertTrue(transport.requests("/approve").isEmpty)
        XCTAssertEqual(review.subject?.command, "make report", "what was read stays until the person asks")
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
        XCTAssertFalse(review.mayAnswer(.deny(reason: "no"), at: reviewTime))

        review.reviewAgain()
        XCTAssertEqual(review.subject?.command, "rm -r /")
        XCTAssertNil(review.result)
        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved"])])
        await review.decide(.approve)
        XCTAssertEqual(try transport.body("/approve")["command_hash"] as? String, "sha256:new")
    }

    func testARefreshNeverSwapsTheCommandUnderThePerson() async throws {
        live()
        let review = await opened(try store())
        live(["working_directory": "/etc"])
        await review.refresh()
        XCTAssertTrue(review.hasChanged)
        XCTAssertEqual(review.subject?.workingDirectory, "/work")
        XCTAssertEqual(review.result?.outcome, .changed)
    }

    func testNothingIsSentWhenItWasSettledOrRanOutMeanwhile() async throws {
        let cases: [([String: Any], DecisionOutcome)] = [
            (["status": "approved"], .resolvedElsewhere), (["status": "denied"], .resolvedElsewhere),
            (["status": "expired"], .expired), (["expired": true], .expired), (["expires_at": 1_766_484_050], .expired),
            (["actionable": false], .withdrawn), (["status": "paused"], .withdrawn),
            (["approve_allowed": false, "approve_blocked_reason": "requester_cannot_decide"],
             .refused(.denied, reason: "requester_cannot_decide")),
        ]
        for (changes, outcome) in cases {
            live()
            let review = await opened(try store())
            live(changes)
            await review.decide(.approve)
            XCTAssertEqual(review.result?.outcome, outcome, "\(changes)")
        }
        XCTAssertTrue(transport.requests("/approve").isEmpty)
    }

    func testAConflictShowsTheLiveState() async throws {
        live()
        transport.set("/approve", status: 409, WorkSamples.error("conflict", reason: "already_decided"))
        let store = try store()
        let review = await opened(store)
        try await decide(review, .approve, thenLive: ["status": "denied", "decision_reason": "Not today"])
        XCTAssertEqual(review.result?.outcome, .resolvedElsewhere)
        XCTAssertNotNil(review.result?.requestID)
        XCTAssertEqual(review.subject?.status, .denied)
        XCTAssertEqual(review.subject?.decisionReason, "Not today")
    }

    func testAConflictOverTheCommandAsksForAnotherReview() async throws {
        live()
        transport.set("/approve", status: 409, WorkSamples.error("conflict", reason: "command_changed"))
        let review = await opened(try store())
        try await decide(review, .approve, thenLive: ["command": "make other", "command_hash": "sha256:other"])
        XCTAssertEqual(review.result?.outcome, .changed)
        XCTAssertEqual(review.subject?.command, "make report")
        review.reviewAgain()
        XCTAssertEqual(review.subject?.command, "make other")
    }

    func testAnUnknownOutcomeIsReadAndNotSentAgain() async throws {
        live()
        transport.fail("/approve", .networkConnectionLost)
        let review = await opened(try store())
        try await decide(review, .approve, thenLive: ["status": "approved"])
        XCTAssertEqual(review.result?.outcome, .resolved, "the server says it is approved")
        XCTAssertEqual(transport.requests("/approve").count, 1)
    }

    func testAnUnknownAnswerThatStillWaitsIsSentAgainWithItsOwnKey() async throws {
        live()
        transport.fail("/approve", .timedOut)
        let review = await opened(try store())
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .unknown)
        XCTAssertTrue(review.canSendAgain)

        // A repeat that is refused says nothing about the first try.
        transport.set("/approve", status: 429, WorkSamples.error("rate_limited"))
        live(["updated_at": 1_766_484_050])
        await review.sendAgain()
        XCTAssertEqual(review.result?.outcome, .unknown)

        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved"])])
        await review.sendAgain()
        XCTAssertEqual(review.result?.outcome, .resolved)
        let keys = transport.keys("/approve")
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(Set(keys).count, 1)
    }

    func testWhileTheOutcomeCannotBeReadNothingCanBeSentAgain() async throws {
        live()
        transport.fail("/approve", .timedOut)
        let review = await opened(try store())
        transport.hold("/approve")
        let task = Task { await review.decide(.approve) }
        try await eventually("the write") { transport.waiting("/approve") == 1 }
        transport.fail(one, .notConnectedToInternet)
        transport.release("/approve")
        await task.value
        XCTAssertEqual(review.result?.outcome, .unknown)
        XCTAssertFalse(review.canSendAgain)
        await review.sendAgain()
        XCTAssertEqual(transport.requests("/approve").count, 1)

        live()
        await review.checkOutcome()
        XCTAssertTrue(review.canSendAgain)
    }

    func testAnotherDecisionGetsAnotherKey() async throws {
        live()
        transport.fail("/approve", .timedOut)
        transport.set("/deny", ["approval": WorkSamples.approval(["status": "denied"])])
        let review = await opened(try store())
        await review.decide(.approve)
        await review.decide(.deny(reason: "Changed my mind"))
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertNotEqual(transport.keys("/approve"), transport.keys("/deny"))
    }

    func testAnEarlierRunWithoutAResultLeavesOnlyDeny() async throws {
        live()
        transport.set("/approve", status: 409, WorkSamples.error("conflict", reason: "approval_prior_outcome_unknown"))
        let store = try store()
        let review = await opened(store)
        await review.decide(.approve)
        guard case .earlierRunUnknown = review.result?.outcome else { return XCTFail("\(String(describing: review.result))") }
        await review.refresh()
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
        XCTAssertTrue(review.mayAnswer(.deny(reason: "no"), at: reviewTime))
        XCTAssertFalse(store.review(approval: "ap-1").mayAnswer(.approve, at: reviewTime), "it survives leaving the screen")
    }

    func testOfflineBeforeSendingIsNotUnknown() async throws {
        live()
        let review = await opened(try store())
        transport.fail(one, .notConnectedToInternet)
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .refused(.offline, reason: nil))
        XCTAssertTrue(review.mayAnswer(.approve, at: reviewTime))
        XCTAssertTrue(transport.requests("/approve").isEmpty)
    }

    func testOneThatIsGoneLeavesTheInbox() async throws {
        live()
        transport.set("/approvals", ["approvals": [WorkSamples.approval()], "total": 1, "contract_version": "1"])
        transport.set("/interactions", ["cases": [[String: Any]](), "truncated": false])
        let store = try store()
        await store.refresh()
        let review = await opened(store)
        transport.set(one, status: 404, WorkSamples.error("not_found"))
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .gone)
        XCTAssertTrue(store.needsMe(at: reviewTime).isEmpty)
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
    }

    func testASettledApprovalLeavesTheInboxAndAnOlderListDoesNotBringItBack() async throws {
        live()
        transport.set("/approvals", [
            "approvals": [WorkSamples.approval(), WorkSamples.approval(["id": "ap-2"])], "total": 2, "contract_version": "1",
        ])
        transport.set("/interactions", ["cases": [[String: Any]](), "truncated": false])
        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved"])])
        let store = try store()
        await store.refresh()
        XCTAssertEqual(store.next(after: "approval:ap-1", at: reviewTime)?.id, "approval:ap-2")
        let review = await opened(store)
        transport.hold("/approvals")
        let refresh = Task { await store.refresh() }
        try await eventually("the list") { transport.waiting("/approvals") == 1 }
        await review.decide(.approve)
        XCTAssertEqual(store.needsMe(at: reviewTime).map(\.id), ["approval:ap-2"])
        transport.release("/approvals")
        await refresh.value
        XCTAssertEqual(store.needsMe(at: reviewTime).map(\.id), ["approval:ap-2"])
        XCTAssertNil(store.next(after: "approval:ap-2", at: reviewTime))
    }

    func testOnlyOneAnswerIsOnItsWay() async throws {
        live()
        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved"])])
        let store = try store()
        let review = await opened(store)
        transport.hold("/approve")
        let first = Task { await review.decide(.approve) }
        try await eventually("the write") { transport.waiting("/approve") == 1 }
        XCTAssertEqual(store.review(approval: "ap-1").sending, .approve, "reopening the screen finds it")
        await store.review(approval: "ap-1").decide(.approve)
        await store.review(approval: "ap-1").refresh()
        transport.release("/approve")
        await first.value
        XCTAssertEqual(transport.requests("/approve").count, 1)
        XCTAssertNil(review.sending)
    }

    func testMembersSeeTheirOwnRequestsButDecideNothing() async throws {
        live()
        transport.set("/approvals", ["approvals": [WorkSamples.approval()], "total": 1, "contract_version": "1"])
        transport.set("/interactions", ["cases": [[String: Any]](), "truncated": false])
        for role in [WorkspaceRole.member, .operatorRole, .viewer, .unknown] {
            let store = try store(role: role)
            await store.refresh()
            XCTAssertTrue(store.needsMe(at: reviewTime).isEmpty, "\(role)")
            XCTAssertEqual(store.waitingOnOthers(at: reviewTime).map(\.id), ["approval:ap-1"])
            let review = await opened(store)
            XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
            XCTAssertFalse(review.mayAnswer(.deny(reason: "no"), at: reviewTime))
            XCTAssertTrue(try XCTUnwrap(transport.requests(one).last?.url?.query).contains("scope=mine"))
        }
    }

    func testASwitchDuringTheReadSendsNothing() async throws {
        live()
        let current = Flag(true)
        let review = await opened(try store(isCurrent: { current.value }))
        transport.hold(one)
        let task = Task { await review.decide(.approve) }
        try await eventually("the read") { transport.waiting(one) == 1 }
        current.value = false
        transport.release(one)
        await task.value
        XCTAssertTrue(transport.requests("/approve").isEmpty)
        XCTAssertNil(review.result)
    }

    func testAnAnswerAfterSignOutIsDropped() async throws {
        live()
        transport.set("/approve", ["approval": WorkSamples.approval(["status": "approved"])])
        let store = try store()
        let review = await opened(store)
        transport.hold("/approve")
        let task = Task { await review.decide(.approve) }
        try await eventually("the write") { transport.waiting("/approve") == 1 }
        store.close()
        transport.release("/approve")
        await task.value
        XCTAssertNil(review.subject)
        XCTAssertNil(review.result)
        XCTAssertNil(review.sending)
        XCTAssertTrue(store.needsMe(at: reviewTime).isEmpty)
    }

    func testProgressNeedsAnApprovedStatus() throws {
        let cases: [(String, String, ApprovalProgress)] = [
            ("pending", "running", .waiting), ("denied", "completed", .denied), ("approved", "approved", .approved),
            ("approved", "completed", .completed), ("approved", "failed", .failed),
            ("approved", "outcome_unknown", .outcomeUnknown), ("approved", "something_new", .approved),
            ("something_new", "completed", .unknown),
        ]
        for (status, display, progress) in cases {
            XCTAssertEqual(try approval(["status": status, "display_state": display]).progress, progress, "\(status) \(display)")
        }
    }
}

@MainActor
final class InteractionReviewTests: XCTestCase {
    private let transport = RoutedTransport()
    private var one: String { "/interactions/\(WorkSamples.uuid)" }

    private func live(_ changes: [String: Any] = [:]) {
        transport.set(one, ["case": WorkSamples.interactionCase(changes)])
    }

    private func opened() async throws -> InteractionReview {
        let review = InboxStore(try context(transport, role: .member), clock: { reviewTime })
            .review(interaction: WorkSamples.uuid)
        await review.refresh()
        return review
    }

    func testThePersonAskedAnswersWithTheHashTheyRead() async throws {
        live()
        transport.set("/resolve", ["case": WorkSamples.interactionCase(["state": "completed"])])
        let review = try await opened()
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .resolved)
        let body = try transport.body("/resolve")
        XCTAssertEqual(body["decision"] as? String, "approve")
        XCTAssertEqual(body["expected_action_hash"] as? String, "sha256:def")
    }

    func testAReplyIsSentOnlyToAQuestion() async throws {
        live(["kind": "consultation"])
        transport.set("/resolve", ["case": WorkSamples.interactionCase(["kind": "consultation", "state": "responded"])])
        let review = try await opened()
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
        await review.decide(.respond("Use the second draft"))
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(try transport.body("/resolve")["response"] as? String, "Use the second draft")
    }

    func testWhatCannotBeAnsweredHereOffersNothing() async throws {
        let answers: [InteractionAnswer] = [.approve, .deny, .askMore, .respond("x")]
        for changes in [["can_decide": false], ["action_kind": "ui_action.choice"], ["kind": "takeover"], ["state": "paused"]]
            as [[String: Any]] {
            live(changes)
            let review = try await opened()
            XCTAssertTrue(answers.allSatisfy { !review.mayAnswer($0, at: reviewTime) }, "\(changes)")
        }
    }

    func testHiddenDetailsLeaveOnlyDeny() async throws {
        live(["action_facts": [["label": "To", "value": "", "withheld": true] as [String: Any]], "can_ask_more": false])
        let review = try await opened()
        XCTAssertFalse(review.mayAnswer(.approve, at: reviewTime))
        XCTAssertTrue(review.mayAnswer(.deny, at: reviewTime))
    }

    func testAnotherActionIsNotApproved() async throws {
        live()
        let review = try await opened()
        live(["action_hash": "sha256:other"])
        await review.decide(.approve)
        XCTAssertEqual(review.result?.outcome, .changed)
        XCTAssertTrue(transport.requests("/resolve").isEmpty)
    }

    func testAskingForMoreWithAnUnknownOutcomeIsNotCalledDone() async throws {
        live()
        transport.fail("/resolve", .timedOut)
        let review = try await opened()
        await review.decide(.askMore)
        XCTAssertEqual(review.result?.outcome, .unknown, "a case that still waits does not show that the request arrived")
        XCTAssertTrue(review.canSendAgain)
        transport.set("/resolve", ["case": WorkSamples.interactionCase()])
        await review.sendAgain()
        XCTAssertEqual(review.result?.outcome, .resolved)
        XCTAssertEqual(Set(transport.keys("/resolve")).count, 1)
    }

    func testAConflictShowsWhatBecameOfIt() async throws {
        live()
        transport.set("/resolve", status: 409, WorkSamples.error("conflict", reason: "case_expired"))
        let review = try await opened()
        transport.hold("/resolve")
        let task = Task { await review.decide(.approve) }
        try await eventually("the write") { transport.waiting("/resolve") == 1 }
        live(["state": "expired"])
        transport.release("/resolve")
        await task.value
        XCTAssertEqual(review.result?.outcome, .expired)
        XCTAssertEqual(review.subject?.summary.state, .expired)
    }
}

@MainActor
final class DecidedApprovalsStoreTests: XCTestCase {
    private let transport = RoutedTransport()

    func testReadsOnlyTheirOwnDecidedRequests() async throws {
        transport.set("/approvals", [
            "approvals": [
                WorkSamples.approval(["id": "old", "status": "approved", "resolved_at": 1_766_484_100]),
                WorkSamples.approval(["id": "new", "status": "approved", "resolved_at": 1_766_484_300]),
                WorkSamples.approval(["id": "waiting"]),
            ], "total": 3, "contract_version": "1",
        ])
        let store = DecidedApprovalsStore(try context(transport))
        await store.refresh()
        XCTAssertEqual(store.approvals.map(\.id), ["new", "old"])
        let queries = transport.requests("/approvals").compactMap { $0.url?.query }
        XCTAssertEqual(queries.count, 3)
        XCTAssertTrue(queries.allSatisfy { $0.contains("scope=mine") })
        XCTAssertEqual(queries.filter { $0.contains("status=pending") }.count, 0)
    }

    func testAFailedRefreshKeepsRowsUntilAccessEnds() async throws {
        transport.set("/approvals", [
            "approvals": [WorkSamples.approval(["status": "denied"])], "total": 1, "contract_version": "1",
        ])
        let store = DecidedApprovalsStore(try context(transport))
        await store.refresh()
        transport.fail("/approvals", .notConnectedToInternet)
        await store.refresh()
        XCTAssertEqual(store.approvals.count, 1)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        transport.set("/approvals", status: 403, WorkSamples.error("forbidden"))
        await store.refresh()
        XCTAssertTrue(store.approvals.isEmpty)
        guard case .failed = store.phase else { return XCTFail("\(store.phase)") }
    }
}

final class Flag: @unchecked Sendable {
    // @unchecked: the value is guarded by `lock`.
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
