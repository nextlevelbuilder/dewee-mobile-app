import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class FeatureControlsStoreTests: XCTestCase {
    private let list = "GET ws1/feature-flags"
    private let change = "PUT feature-flags/web_search"
    private let allowed = WorkspaceCapabilities(contractVersion: "1", features: [:], featureFlags: .init(state: .on))

    private func flag(_ id: String = "web_search", override: Bool? = nil, _ more: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "id": id, "group": "tools", "scope": "tenant", "description": "Search the web", "risk_note": "Costs money",
            "effective": override ?? true, "override": override as Any? ?? NSNull(), "source": override == nil ? "system" : "override",
            "killed": false, "system_effective": true, "capped_by_system": false, "parents": [String](), "blocked_by": [String](),
        ]
        row.merge(more) { $1 }
        return row
    }

    private func answer(_ rows: [String: Any]..., ignored: Bool = false) -> QueuedTransport.Answer {
        .json(200, ["flags": rows, "ignore_overrides": ignored])
    }

    private func loaded(
        _ transport: QueuedTransport, role: WorkspaceRole = .owner, capabilities: WorkspaceCapabilities? = nil
    ) async throws -> FeatureControlsStore {
        let store = FeatureControlsStore(try workspace(transport, role: role, capabilities: capabilities ?? allowed))
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        return store
    }

    func testOnlyOwnersAndAdminsAreOfferedAChange() async throws {
        for (role, expected) in [(WorkspaceRole.owner, true), (.admin, true), (.operatorRole, false), (.member, false), (.viewer, false), (.unknown, false)] {
            let transport = QueuedTransport()
            transport.on(list, answer(flag()))
            let store = try await loaded(transport, role: role)
            XCTAssertEqual(store.mayChange(store.flags[0]), expected, "\(role)")
            await store.set("web_search", to: .off)
            XCTAssertEqual(transport.requests(change).count, expected ? 1 : 0)
        }
    }

    func testNothingIsOfferedThatWouldHaveNoEffectOrIsNotTheWorkspaces() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag("a", override: nil, ["killed": true]), flag("b", override: nil, ["scope": "global"]), flag("c")))
        let store = try await loaded(transport)
        XCTAssertEqual(store.flags.map(store.mayChange), [false, false, true])
        transport.on(list, answer(flag(), ignored: true))
        await store.refresh()
        XCTAssertFalse(store.mayChange(store.flags[0]))
        XCTAssertTrue(store.choicesIgnored)
        transport.on(list, answer(flag()))
        let closed = try await loaded(transport, capabilities: WorkspaceCapabilities(contractVersion: "1", features: [:]))
        XCTAssertFalse(closed.mayChange(closed.flags[0]))
    }

    func testTheReasonIsTheMostDecisiveOne() throws {
        func reason(_ more: [String: Any], override: Bool? = nil) throws -> FeatureFlagReason {
            try JSONDecoder().decode(
                WorkspaceFeatureFlag.self,
                from: JSONSerialization.data(withJSONObject: flag(override: override, more))).reason
        }
        XCTAssertEqual(try reason([:]), .systemDefault)
        XCTAssertEqual(try reason([:], override: true), .workspaceChoice)
        XCTAssertEqual(try reason(["killed": true, "effective": false, "blocked_by": ["x"]]), .stopped)
        XCTAssertEqual(try reason(["effective": false, "capped_by_system": true], override: true), .heldBySystem)
        XCTAssertEqual(try reason(["effective": false, "blocked_by": ["x"]], override: true), .needs(["x"]))
        XCTAssertEqual(try reason(["source": "moon"]), .unknown)
    }

    func testAConfirmedChangeReadsEveryFeatureAgain() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag(), flag("child")), answer(flag(override: false), flag("child", override: nil, ["effective": false, "blocked_by": ["web_search"]])))
        transport.on(change, .json(200, ["flag": flag(override: false), "ignore_overrides": false]))
        let store = try await loaded(transport)
        let done = await store.set("web_search", to: .off)
        XCTAssertTrue(done)
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.flags[1].reason, .needs(["web_search"]))
        XCTAssertEqual(transport.requests(change).first?.jsonBody["enabled"] as? Bool, false)
        await store.set("web_search", to: .followDefault)
        XCTAssertTrue(transport.requests(change)[1].jsonBody["enabled"] is NSNull)
    }

    func testAChoiceIsNeverShownBeforeTheServerAnswers() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag()))
        transport.on(change, .json(200, ["flag": flag(override: false), "ignore_overrides": false]))
        transport.hold(change)
        let store = try await loaded(transport)
        let work = Task { await store.set("web_search", to: .off) }
        try await eventually("the request") { transport.isWaiting }
        XCTAssertEqual(store.changing, "web_search")
        XCTAssertEqual(FeatureControlsStore.choice(of: store.flags[0]), .followDefault)
        let second = await store.set("web_search", to: .on)
        XCTAssertFalse(second)
        transport.release()
        _ = await work.value
        XCTAssertNil(store.changing)
        XCTAssertEqual(transport.requests(change).count, 1)
    }

    func testARefusalKeepsTheChoiceAndItsRequestID() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag()))
        transport.on(change, .json(403, refusal("forbidden")))
        let store = try await loaded(transport)
        let done = await store.set("web_search", to: .off)
        XCTAssertFalse(done)
        guard case .refused = store.problem?.kind else { return XCTFail("\(String(describing: store.problem))") }
        XCTAssertNotNil(store.problem?.requestID)
        XCTAssertEqual(FeatureControlsStore.choice(of: store.flags[0]), .followDefault)
    }

    func testAnUnclearChangeIsSettledByTheLiveState() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag()), answer(flag(override: false)))
        transport.on(change, .fail(.timedOut))
        let taken = try await loaded(transport)
        let done = await taken.set("web_search", to: .off)
        XCTAssertTrue(done)
        XCTAssertNil(taken.problem)

        transport.on(list, answer(flag()))
        let untouched = try await loaded(transport)
        await untouched.set("web_search", to: .off)
        XCTAssertEqual(untouched.problem?.kind, .notChanged)

        transport.on(list, answer(flag()), .fail(.notConnectedToInternet))
        let unread = try await loaded(transport)
        await unread.set("web_search", to: .off)
        XCTAssertEqual(unread.problem?.kind, .unconfirmed)
        XCTAssertEqual(transport.requests(change).count, 3, "never repeated by itself")
    }

    func testAnAnswerAfterClosingChangesNothing() async throws {
        let transport = QueuedTransport()
        transport.on(list, answer(flag()))
        transport.on(change, .json(200, ["flag": flag(override: false), "ignore_overrides": false]))
        transport.hold(change)
        let store = try await loaded(transport)
        let work = Task { await store.set("web_search", to: .off) }
        try await eventually("the request") { transport.isWaiting }
        store.close()
        transport.release()
        _ = await work.value
        XCTAssertTrue(store.flags.isEmpty)
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.phase, .loading)
    }
}
