import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

@MainActor
final class AutomationStoreTests: XCTestCase {
    private let status = "GET automation/status"
    private let pause = "POST automation/pause-all"
    private let resume = "POST automation/resume"

    private func body(active: Bool, canManage: Bool = true) -> [String: Any] {
        [
            "active": active, "paused_at": active ? "2026-12-29T09:00:00Z" : NSNull(), "partial_failure": false,
            "can_manage": canManage, "coverage": ["cron"],
            "totals": ["paused": 0, "failed": 0, "restored": 0, "skipped_modified": 0, "restore_failed": 0],
            "categories": ["cron": ["running": 1, "paused": 0, "cancelled": 0]], "running": 1,
            "spend": ["today_usd": 1.5, "daily_cap_usd": 10, "cap_known": true, "budget_paused": false],
        ]
    }

    private final class Keys: @unchecked Sendable {
        // @unchecked: `count` is guarded by `lock`.
        private let lock = NSLock()
        private var count = 0
        func next() -> String {
            lock.withLock {
                count += 1
                return "key-\(count)"
            }
        }
    }

    private func store(_ transport: QueuedTransport, current: Flag = Flag()) throws -> AutomationStore {
        let keys = Keys()
        return AutomationStore(try workspace(transport, current: current), makeKey: { keys.next() })
    }

    private func keys(_ transport: QueuedTransport, _ route: String) -> [String?] {
        transport.requests(route).map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
    }

    func testReadsStatusAndSpend() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)))
        let store = try store(transport)
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertEqual(store.state?.spend?.dailyCap, .limit(10))
        XCTAssertEqual(store.state?.spend?.todayUSD, 1.5)
        XCTAssertFalse(store.isPaused)
    }

    func testPauseSendsANewKeyAndReadsAgain() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)), .json(200, body(active: true)), .json(200, body(active: true)),
                     .json(200, body(active: false)))
        transport.on(pause, .json(200, body(active: true)))
        transport.on(resume, .json(200, body(active: false)))
        let store = try store(transport)
        await store.refresh()
        await store.perform(.pauseAll)
        XCTAssertTrue(store.isPaused)
        XCTAssertNil(store.problem)
        XCTAssertEqual(transport.requests(status).count, 2)
        await store.refresh()
        await store.perform(.resume)
        XCTAssertFalse(store.isPaused)
        XCTAssertEqual(keys(transport, pause), ["key-1"])
        XCTAssertEqual(keys(transport, resume), ["key-2"])
    }

    func testAMemberSendsNothing() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false, canManage: false)))
        let store = try store(transport)
        await store.refresh()
        await store.perform(.pauseAll)
        XCTAssertTrue(transport.requests(pause).isEmpty)
    }

    func testUnclearOutcomeReadsStatusAndRetriesWithTheSameKey() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)), .json(200, body(active: false)), .json(200, body(active: true)))
        transport.on(pause, .json(503, refusal("runtime_unavailable")), .json(200, body(active: true)))
        let store = try store(transport)
        await store.refresh()
        await store.perform(.pauseAll)
        XCTAssertEqual(store.problem?.kind, .notDone)
        XCTAssertEqual(store.problem?.mayRetry, true)
        await store.retry()
        XCTAssertNil(store.problem)
        XCTAssertTrue(store.isPaused)
        XCTAssertEqual(keys(transport, pause), ["key-1", "key-1"])
    }

    func testUnclearOutcomeThatTookEffectIsNoProblem() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)), .json(200, body(active: true)))
        transport.on(pause, .fail(.timedOut))
        let store = try store(transport)
        await store.refresh()
        await store.perform(.pauseAll)
        XCTAssertNil(store.problem)
        XCTAssertTrue(store.isPaused)
    }

    func testUnreadableStateAfterAnUnclearOutcomeIsUnconfirmed() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)), .fail(.timedOut))
        transport.on(pause, .fail(.timedOut))
        let store = try store(transport)
        await store.refresh()
        await store.perform(.pauseAll)
        XCTAssertEqual(store.problem?.kind, .unconfirmed)
        XCTAssertNotNil(store.staleFailure)
    }

    func testRefusalsOfferNoRetry() async throws {
        for (code, status, kind) in [
            ("workspace_spend_exhausted", 409, AutomationStore.Problem.Kind.spendExhausted),
            ("conflict", 409, .busy), ("forbidden", 403, .refused(.denied)), ("rate_limited", 429, .refused(.rateLimited)),
        ] {
            let transport = QueuedTransport()
            transport.on(self.status, .json(200, body(active: true)))
            transport.on(resume, .json(status, refusal(code)))
            let store = try store(transport)
            await store.refresh()
            await store.perform(.resume)
            XCTAssertEqual(store.problem?.kind, kind, code)
            XCTAssertEqual(store.problem?.mayRetry, false, code)
            await store.retry()
            XCTAssertEqual(transport.requests(resume).count, 1, code)
        }
    }

    func testSwitchedOffInTheWorkspace() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(404, refusal("client_unavailable")))
        let store = try store(transport)
        await store.refresh()
        XCTAssertTrue(store.isSwitchedOff)
        XCTAssertNil(store.state)
    }

    func testAClosedWorkspaceKeepsNothing() async throws {
        let transport = QueuedTransport()
        transport.on(status, .json(200, body(active: false)))
        transport.hold(status)
        let store = try store(transport)
        let read = Task { await store.refresh() }
        while !transport.isWaiting { await Task.yield() }
        store.close()
        transport.release()
        await read.value
        XCTAssertNil(store.state)
        XCTAssertEqual(store.phase, .loading)
    }
}
