import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class DevicesStoreTests: XCTestCase {
    private let laptop = "11111111-1111-4111-8111-111111111111"
    private let browser = "22222222-2222-4222-8222-222222222222"
    private let grantID = "33333333-3333-4333-8333-333333333333"
    private let otherGrant = "44444444-4444-4444-8444-444444444444"

    private func device(_ id: String, _ status: String = "active") -> [String: Any] {
        ["id": id, "name": "Laptop", "kind": "desktop", "state": status, "created_at": "2026-12-01T00:00:00Z"]
    }

    private func grant(_ id: String, on device: String, state: String = "active", _ more: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "id": id, "device_id": device, "kind": "browser", "state": state, "scope_summary": "read example.com",
            "expires_at": "2026-12-24T00:00:00Z", "agents": [["id": "a1", "name": "Mia"]], "access": "read",
            "sites": ["Example.com"], "tab_only": false,
        ]
        row.merge(more) { $1 }
        return row
    }

    private let devicesRoute = "GET ws1/devices"
    private let grantsRoute = "GET devices/grants"

    private func loaded(_ transport: QueuedTransport, current: Flag = Flag()) async throws -> DevicesStore {
        transport.on(devicesRoute, .json(200, ["devices": [device(laptop), device(browser)]]))
        transport.on(grantsRoute, .json(200, ["grants": [grant(grantID, on: laptop)]]))
        let store = DevicesStore(try workspace(transport, current: current))
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        return store
    }

    // MARK: Reading

    func testAccessIsListedUnderItsDeviceAndAccessOnUnknownDevicesComesLast() async throws {
        let transport = QueuedTransport()
        transport.on(devicesRoute, .json(200, ["devices": [device(laptop), device(laptop), device(browser, "revoked"), ["name": 1]]]))
        transport.on(grantsRoute, .json(200, ["grants": [
            grant(grantID, on: browser), grant(otherGrant, on: laptop), grant(otherGrant, on: laptop), ["id": "x"],
        ]]))
        let store = DevicesStore(try workspace(transport))
        await store.refresh()
        XCTAssertEqual(store.groups.map(\.id), [laptop, browser])
        XCTAssertNil(store.groups[1].device)
        XCTAssertEqual(store.groups[0].access.map(\.id), [otherGrant])
        XCTAssertEqual(store.unreadableDevices, 1)
        XCTAssertEqual(store.unreadableAccess, 1)
    }

    func testAListWithNothingReadableIsAFailureAndNeverAnEmptyList() async throws {
        let transport = QueuedTransport()
        transport.on(devicesRoute, .json(200, ["devices": [["name": 1]]]))
        transport.on(grantsRoute, .json(200, ["grants": []]))
        let store = DevicesStore(try workspace(transport))
        await store.refresh()
        XCTAssertEqual(store.phase, .failed(LoadFailure(kind: .unknown)))
    }

    func testDevicesStayWhenAccessCannotBeRead() async throws {
        let transport = QueuedTransport()
        transport.on(devicesRoute, .json(200, ["devices": [device(laptop)]]))
        transport.on(grantsRoute, .json(503, refusal("unavailable")))
        let store = DevicesStore(try workspace(transport))
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        XCTAssertFalse(store.hasReadAccess)
        XCTAssertEqual(store.accessFailure?.kind, .unavailable)
        XCTAssertNotNil(store.accessFailure?.requestID)
    }

    func testALaterFailureKeepsWhatWasReadUnlessAccessEnded() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        transport.on(devicesRoute, .fail(.notConnectedToInternet))
        await store.refresh()
        XCTAssertEqual(store.devices.count, 2)
        XCTAssertEqual(store.staleFailure?.kind, .offline)
        transport.on(devicesRoute, .json(403, refusal("not_a_member")))
        await store.refresh()
        XCTAssertTrue(store.devices.isEmpty)
        XCTAssertTrue(store.access.isEmpty)
        guard case .failed = store.phase else { return XCTFail("\(store.phase)") }
    }

    // MARK: What a grant says

    private func access(_ more: [String: Any], state: String = "active") throws -> DeviceAccess? {
        let data = try JSONSerialization.data(withJSONObject: grant(grantID, on: laptop, state: state, more))
        return DeviceAccess(try JSONDecoder().decode(DeviceGrant.self, from: data))
    }

    private func desktop(_ more: [String: Any] = [:]) -> [String: Any] {
        ["kind": "desktop", "mode": ["access": "control", "presence": "background"], "resource": "app:Notes",
         "actions": ["pointer.click"], "agent": ["id": "a1", "name": ""]].merging(more) { $1 }
    }

    func testBrowserAndDesktopAccessAreReadInFull() throws {
        XCTAssertEqual(try access([:])?.scope, .browser(mayAct: false, sites: ["example.com"], oneTabOnly: false))
        let app = try XCTUnwrap(try access(desktop()))
        guard case .desktop(let scope) = app.scope else { return XCTFail("\(app.scope)") }
        XCTAssertTrue(scope.mayControl)
        XCTAssertFalse(scope.inForeground)
        XCTAssertEqual(scope.resource, .app("Notes"))
        XCTAssertEqual(scope.actions, ["pointer.click"])
        XCTAssertNil(app.agents.first?.name)
        for (sent, read) in [("desktop:1", DeviceAccess.Resource.wholeDesktop), ("folder:x", .folder), ("moon:1", .other)] {
            guard case .desktop(let scope) = try access(desktop(["resource": sent]))?.scope else { return XCTFail(sent) }
            XCTAssertEqual(scope.resource, read)
        }
    }

    func testClipboardAccessAloneIsToldApart() throws {
        for (actions, expected) in [(["clipboard.read"], true), (["clipboard.read", "pointer.click"], false), ([], false)] {
            guard case .desktop(let scope) = try access(desktop(["actions": actions]))?.scope else { return XCTFail() }
            XCTAssertEqual(scope.isClipboardOnly, expected)
        }
    }

    func testAccessThatCannotBeDescribedInFullIsNotShownAsLess() throws {
        XCTAssertNil(try access(["access": "admin"]))
        XCTAssertNil(try access(["sites": ["ok.example", "bad site"]]))
        XCTAssertNil(try access(["sites": ["ok.example", 7]]))
        XCTAssertNil(try access(["tab_only": NSNull()]))
        XCTAssertNil(try access(["expires_at": "soon"]))
        XCTAssertNil(try access([:], state: "paused"))
        XCTAssertNil(try access(desktop(["mode": ["access": "control"]])))
        XCTAssertNil(try access(desktop(["actions": [1]])))
    }

    func testAnUnknownKindIsShownWithoutOfferingToRevokeIt() throws {
        let other = try XCTUnwrap(try access(["kind": "phone", "scope_summary": "calls\u{202e}"]))
        XCTAssertEqual(other.scope, .other("calls"))
        XCTAssertFalse(other.mayRevoke)
        XCTAssertEqual(try access([:])?.mayRevoke, true)
        XCTAssertEqual(try access([:], state: "expired")?.mayRevoke, false)
    }

    // MARK: Taking back

    private var revokeGrant: String { "POST devices/grants/\(grantID)/revoke" }
    private var revokeLaptop: String { "POST devices/\(laptop)/revoke" }

    func testNothingIsSentBeforeThePersonConfirms() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        store.ask(.access(grantID), name: "Mia")
        XCTAssertEqual(store.revocation?.step, .confirming)
        XCTAssertTrue(transport.requests(revokeGrant).isEmpty)
        store.dismiss()
        XCTAssertNil(store.revocation)
        store.ask(.access(otherGrant), name: "gone")
        XCTAssertNil(store.revocation)
    }

    func testRevokedIsShownOnlyAfterTheServerSaysSo() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        transport.on(revokeGrant, .json(200, ["grant": grant(grantID, on: laptop, state: "revoked")]))
        transport.on(grantsRoute, .json(200, ["grants": [grant(grantID, on: laptop, state: "revoked")]]))
        transport.hold(revokeGrant)
        store.ask(.access(grantID), name: "Mia")
        let work = Task { await store.confirm() }
        try await eventually("the request") { transport.isWaiting }
        XCTAssertEqual(store.revocation?.step, .working)
        XCTAssertEqual(store.access.first?.state, .active)
        store.dismiss()
        XCTAssertNotNil(store.revocation, "a request under way cannot be dismissed")
        await store.confirm()
        transport.release()
        await work.value
        XCTAssertEqual(store.revocation?.step, .finished(.done, requestID: nil))
        XCTAssertEqual(store.access.first?.state, .revoked)
        XCTAssertEqual(transport.requests(revokeGrant).count, 1)
    }

    func testAnUnconfirmedRevokeIsRepeatedOnlyWithItsOwnKey() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        transport.on(revokeGrant, .fail(.timedOut), .json(200, ["grant": grant(grantID, on: laptop, state: "revoked")]))
        store.ask(.access(grantID), name: "Mia")
        await store.confirm()
        guard case .finished(.unconfirmed, let requestID?) = store.revocation?.step else {
            return XCTFail("\(String(describing: store.revocation))")
        }
        XCTAssertFalse(requestID.isEmpty)
        XCTAssertEqual(store.revocation?.mayTryAgain, true)
        await store.confirm()
        XCTAssertEqual(store.revocation?.step, .finished(.done, requestID: nil))
        let keys = transport.requests(revokeGrant).map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys.count, 2)
        XCTAssertNotNil(keys[0])
        XCTAssertEqual(keys[0], keys[1])

        store.dismiss()
        store.ask(.device(laptop), name: "Laptop")
        transport.on(revokeLaptop, .json(200, ["device": device(laptop, "revoked")]))
        await store.confirm()
        XCTAssertNotEqual(transport.requests(revokeLaptop).first?.value(forHTTPHeaderField: "Idempotency-Key"), keys[0])
    }

    func testTryAgainNeedsAFreshListThatStillShowsTheAccess() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        transport.on(revokeGrant, .fail(.timedOut))
        transport.on(grantsRoute, .fail(.notConnectedToInternet))
        store.ask(.access(grantID), name: "Mia")
        await store.confirm()
        XCTAssertEqual(store.revocation?.mayTryAgain, false)
        await store.confirm()
        XCTAssertEqual(transport.requests(revokeGrant).count, 1)

        store.dismiss()
        transport.on(grantsRoute, .json(200, ["grants": [grant(grantID, on: laptop)]]), .json(200, ["grants": []]))
        await store.refresh()
        store.ask(.access(grantID), name: "Mia")
        await store.confirm()
        XCTAssertEqual(store.revocation?.mayTryAgain, false, "it is not in the list any more")
    }

    func testRefusalsAreToldApart() async throws {
        let cases: [(QueuedTransport.Answer, DevicesStore.Result)] = [
            (.json(403, refusal("forbidden")), .denied), (.json(404, refusal("not_found")), .gone),
            (.json(429, refusal("rate_limited")), .busy), (.json(409, refusal("conflict")), .refused),
            (.json(401, refusal("unauthorized")), .signedOut), (.json(500, refusal("internal")), .unconfirmed),
            (.json(200, ["device": device(laptop)]), .unconfirmed),
        ]
        for (answer, expected) in cases {
            let transport = QueuedTransport()
            let store = try await loaded(transport)
            transport.on(revokeLaptop, answer)
            store.ask(.device(laptop), name: "Laptop")
            await store.confirm()
            guard case .finished(let result, _) = store.revocation?.step else { return XCTFail("\(expected)") }
            XCTAssertEqual(result, expected)
            XCTAssertEqual(store.revocation?.mayTryAgain, expected == .busy || expected == .unconfirmed)
        }
    }

    func testAccessThatRanOutBeforeTheRevokeCountsAsEnded() async throws {
        let transport = QueuedTransport()
        let store = try await loaded(transport)
        transport.on(revokeGrant, .json(200, ["grant": grant(grantID, on: laptop, state: "expired")]))
        store.ask(.access(grantID), name: "Mia")
        await store.confirm()
        XCTAssertEqual(store.revocation?.step, .finished(.done, requestID: nil))
    }

    func testWithoutAUsableSignInNothingWasSent() async throws {
        let transport = QueuedTransport()
        transport.on(devicesRoute, .json(200, ["devices": [device(laptop)]]))
        transport.on(grantsRoute, .json(200, ["grants": []]))
        let tokens = SwitchableTokens()
        let store = DevicesStore(try workspace(transport, tokens: tokens))
        await store.refresh()
        tokens.error = .refreshUnavailable(.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "r1"))
        store.ask(.device(laptop), name: "Laptop")
        await store.confirm()
        XCTAssertEqual(store.revocation?.step, .finished(.busy, requestID: "r1"))
        XCTAssertTrue(transport.requests(revokeLaptop).isEmpty)
    }

    func testAnAnswerAfterTheWorkspaceWasLeftChangesNothing() async throws {
        let transport = QueuedTransport()
        let current = Flag()
        let store = try await loaded(transport, current: current)
        transport.on(revokeGrant, .json(200, ["grant": grant(grantID, on: laptop, state: "revoked")]))
        transport.hold(revokeGrant)
        store.ask(.access(grantID), name: "Mia")
        let work = Task { await store.confirm() }
        try await eventually("the request") { transport.isWaiting }
        current.end()
        store.close()
        transport.release()
        await work.value
        XCTAssertNil(store.revocation)
        XCTAssertTrue(store.devices.isEmpty)
        XCTAssertEqual(store.phase, .loading)
    }
}

private final class SwitchableTokens: AccessTokenProviding, @unchecked Sendable {
    // @unchecked: `stored` is guarded by `lock`.
    private let lock = NSLock()
    private var stored: AuthError?
    var error: AuthError? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func accessToken() async throws -> String {
        if let error { throw error }
        return "dfa_SYNTHETIC"
    }

    func refreshAfterUnauthorized(rejected: String) async throws -> String {
        throw error ?? AuthError.sessionEnded(requestID: "req-ended")
    }
}
