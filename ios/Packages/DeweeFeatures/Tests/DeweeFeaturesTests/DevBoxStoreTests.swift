import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class Clock: @unchecked Sendable {
    // @unchecked: set by the test between awaits only.
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

private struct RenewingTokens: AccessTokenProviding {
    func accessToken() async throws -> String { "dfa_SYNTHETIC" }
    func refreshAfterUnauthorized(rejected: String) async throws -> String { "dfa_RENEWED" }
}

@MainActor
final class DevBoxStoreTests: XCTestCase {
    private let boxID = "00000000-0000-4000-8000-0000000000b1"
    private let listRoute = "GET ws1/devboxes"
    private var boxRoute: String { "GET devboxes/\(boxID)" }
    private func route(_ action: String) -> String { "POST devboxes/\(boxID)/\(action)" }

    private func box(_ state: String, revision: String? = "r1", canControl: Bool = true) -> [String: Any] {
        var box: [String: Any] = ["id": boxID, "name": "build", "state": state, "preset": "small", "can_control": canControl]
        if let revision { box["revision"] = revision }
        return box
    }

    private func loaded(
        _ transport: QueuedTransport, _ state: String, control: CapabilityState = .on, clock: Clock = Clock()
    ) async throws -> DevBoxStore {
        transport.on(listRoute, .json(200, ["devboxes": [box(state)], "truncated": false]))
        let context = try workspace(transport, role: .member, capabilities: WorkspaceCapabilities(
            contractVersion: "1", features: ["devbox": .init(state: .on), "devbox_control": .init(state: control)],
            featureFlags: .init(state: .on)))
        let store = DevBoxStore(context, now: { clock.now }, sleep: { _ in })
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        return store
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testOnlyAPermittedBoxWithARevisionOffersButtons() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "ready")
        XCTAssertEqual(store.offers(for: try XCTUnwrap(store.box(boxID))), [.sleep, .stop])
        for row in [box("ready", canControl: false), box("ready", revision: nil), box("migrating"), box("failed")] {
            transport.on(listRoute, .json(200, ["devboxes": [row], "truncated": false]))
            await store.refresh()
            XCTAssertEqual(store.offers(for: try XCTUnwrap(store.box(boxID))), [], "\(row)")
        }
        let readOnly = try await loaded(QueuedTransport(), "ready", control: .scopeRequired)
        XCTAssertEqual(readOnly.offers(for: try XCTUnwrap(readOnly.box(boxID))), [])
    }

    func testInterruptIsSentOnlyAfterThePersonConfirms() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "ready")
        transport.on(route("sleep"),
            .json(409, refusal("devbox_tasks_running")),
            .json(200, ["devbox": box("sleeping", revision: "r2"), "checks_waiting": true]))
        await store.press(.sleep, on: boxID)
        XCTAssertEqual(store.control(of: boxID).confirmation?.action, .sleep)
        XCTAssertEqual(store.offers(for: try XCTUnwrap(store.box(boxID))), [])
        XCTAssertNil(try body(transport.requests(route("sleep"))[0])["interrupt_tasks"])
        XCTAssertEqual(transport.requests(route("sleep")).count, 1)

        await store.confirmInterrupt(boxID)
        let sent = try body(transport.requests(route("sleep"))[1])
        XCTAssertEqual(sent["interrupt_tasks"] as? Bool, true)
        XCTAssertEqual(sent["revision"] as? String, "r1")
        XCTAssertEqual(store.control(of: boxID).note?.kind, .asleep)
        XCTAssertEqual(store.control(of: boxID).note?.checksWaiting, true)
        XCTAssertEqual(store.box(boxID)?.state, .sleeping)
    }

    func testLettingWorkGoOnSendsNothing() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "ready")
        transport.on(route("stop"), .json(409, refusal("devbox_tasks_running")))
        await store.press(.stop, on: boxID)
        store.keepWork(boxID)
        await store.confirmInterrupt(boxID)
        XCTAssertEqual(store.control(of: boxID).note?.kind, .kept)
        XCTAssertEqual(transport.requests(route("stop")).count, 1)
    }

    func testAnUnknownResultReadsTheBoxBeforeAnythingIsOfferedAgain() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "ready")
        transport.on(route("stop"), .json(503, refusal("runtime_unavailable", details: ["reason": "devbox_result_unknown"])))
        transport.on(boxRoute, .fail(.timedOut), .json(200, ["devbox": box("ready", revision: "r2")]))
        await store.press(.stop, on: boxID)
        XCTAssertEqual(store.control(of: boxID).note?.kind, .unknown)
        XCTAssertTrue(store.control(of: boxID).mustReread)
        XCTAssertEqual(store.offers(for: try XCTUnwrap(store.box(boxID))), [])

        await store.reread(boxID)
        XCTAssertEqual(store.offers(for: try XCTUnwrap(store.box(boxID))), [.sleep, .stop])
        XCTAssertEqual(store.control(of: boxID).note?.kind, .unknown)
        XCTAssertEqual(transport.requests(route("stop")).count, 1)
    }

    func testRefusalsSayWhatHappened() async throws {
        let cases: [(Int, String, [String: Any], DevBoxNoteKind)] = [
            (409, "devbox_changed", [:], .changed), (409, "conflict", [:], .changed), (409, "devbox_busy", [:], .busy),
            (409, "devbox_capacity", [:], .capacity), (503, "runtime_unavailable", ["reason": "devbox_unavailable"], .unavailable),
            (503, "runtime_unavailable", [:], .unknown), (502, "upstream", [:], .unknown), (403, "forbidden", [:], .denied),
            (403, "scope_required", [:], .signInAgain), (429, "rate_limited", [:], .limited),
        ]
        for (status, code, details, kind) in cases {
            let transport = QueuedTransport()
            let store = try await loaded(transport, "sleeping")
            transport.on(route("wake"), .json(status, refusal(code, details: details)))
            transport.on(boxRoute, .json(200, ["devbox": box("sleeping")]))
            await store.press(.wake, on: boxID)
            XCTAssertEqual(store.control(of: boxID).note?.kind, kind, code)
            XCTAssertNotNil(store.control(of: boxID).note?.requestID, code)
            XCTAssertEqual(transport.requests(route("wake")).count, 1, code)
        }
    }

    func testARefusedTokenNeverSendsTheActionAgain() async throws {
        let transport = QueuedTransport()
        transport.on(listRoute, .json(200, ["devboxes": [box("sleeping")], "truncated": false]))
        transport.on(route("wake"), .json(401, refusal("unauthorized")))
        transport.on(boxRoute, .json(200, ["devbox": box("sleeping")]))
        let context = try workspace(transport, role: .member, capabilities: WorkspaceCapabilities(
            contractVersion: "1", features: ["devbox": .init(state: .on), "devbox_control": .init(state: .on)],
            featureFlags: .init(state: .on)), tokens: RenewingTokens())
        let store = DevBoxStore(context)
        await store.refresh()
        await store.press(.wake, on: boxID)
        XCTAssertEqual(transport.requests(route("wake")).count, 1)
        XCTAssertEqual(store.control(of: boxID).note?.kind, .notRepeated)
    }

    func testAWokenBoxIsReadUntilItIsReady() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "sleeping")
        transport.on(route("wake"), .json(202, ["devbox": box("provisioning", revision: "r2")]))
        transport.on(boxRoute,
            .json(200, ["devbox": box("provisioning", revision: "r2")]),
            .json(200, ["devbox": box("ready", revision: "r3")]))
        await store.press(.wake, on: boxID)
        XCTAssertEqual(store.control(of: boxID).note?.kind, .starting)
        await store.follow()
        XCTAssertEqual(transport.requests(boxRoute).count, 2)
        XCTAssertEqual(store.control(of: boxID).note?.kind, .on)
        XCTAssertEqual(store.box(boxID)?.state, .ready)
    }

    func testFollowingEndsAfterItsLimit() async throws {
        let transport = QueuedTransport()
        let clock = Clock()
        let store = try await loaded(transport, "sleeping", clock: clock)
        transport.on(route("wake"), .json(202, ["devbox": box("provisioning")]))
        await store.press(.wake, on: boxID)
        clock.now += DevBoxStore.followLimit
        await store.follow()
        XCTAssertEqual(store.control(of: boxID).note?.kind, .slow)
        XCTAssertEqual(transport.requests(boxRoute).count, 0)
    }

    func testAListThatCannotBeReadKeepsWhatWasShownUnlessAccessEnded() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport, "ready")
        transport.on(listRoute, .json(503, refusal("unavailable")))
        await store.refresh()
        XCTAssertEqual(store.boxes.count, 1)
        XCTAssertNotNil(store.staleFailure)
        transport.on(listRoute, .json(403, refusal("forbidden")))
        await store.refresh()
        XCTAssertEqual(store.boxes, [])
    }
}
