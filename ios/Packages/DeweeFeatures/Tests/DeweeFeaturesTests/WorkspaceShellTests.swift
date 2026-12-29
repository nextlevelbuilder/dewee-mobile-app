import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// A feature store as a lane writes one, recording what the shell asks of it.
@MainActor
private final class NoteStore: WorkspaceStore {
    let context: WorkspaceContext
    private(set) var refreshes = 0
    private(set) var isClosed = false

    init(_ context: WorkspaceContext) { self.context = context }

    func refresh() async { refreshes += 1 }
    func close() { isClosed = true }
}

@MainActor
private final class AdoptingStore: WorkspaceStore {
    private(set) var context: WorkspaceContext
    init(_ context: WorkspaceContext) { self.context = context }
    func refresh() async {}
    func adopt(_ context: WorkspaceContext) -> Bool {
        self.context = context
        return true
    }
    func close() {}
}

@MainActor
final class WorkspaceShellTests: XCTestCase {
    private var defaults: UserDefaults!
    private var transport: RoutedTransport!
    private let scopes = SessionScopeController()
    private var purges = 0

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "workspace-shell-tests-\(UUID().uuidString)")
        transport = RoutedTransport()
        me("user-1")
        list([("ws1", "owner", "active"), ("ws2", "member", "active")])
        capabilities("ws1", work: "on")
        capabilities("ws2", work: "off")
    }

    private func me(_ id: String) {
        transport.set("/me", [
            "user": ["id": id, "email": "\(id)@example.invalid", "display_name": "Synthetic"],
            "auth": ["mode": "client", "client_id": "dewee-ios", "scopes": ["workspaces"], "expires_at": 1_766_484_600] as [String: Any],
        ])
    }

    private func list(_ rows: [(String, String, String)]) {
        transport.set("/workspaces", ["workspaces": rows.map { ["id": $0.0, "name": $0.0, "role": $0.1, "status": $0.2] }])
    }

    private func capabilities(_ workspace: String, work: String, flags: String? = nil) {
        var body: [String: Any] = ["contract_version": "1", "features": ["work": ["state": work]]]
        if let flags { body["feature_flags"] = ["state": flags] }
        transport.set("/\(workspace)/capabilities", body)
    }

    private func shell() throws -> WorkspaceShell {
        WorkspaceShell(
            relay: try relay(transport), tokens: SyntheticTokens(), scopes: scopes, defaults: defaults,
            onAccountChange: { [unowned self] in purges += 1 })
    }

    private func loaded() async throws -> WorkspaceShell {
        let shell = try shell()
        await shell.load()
        XCTAssertEqual(shell.phase, .ready)
        return shell
    }

    func testOpensTheFirstUsableWorkspaceWithItsRoleAndCapabilities() async throws {
        list([("ws0", "owner", "not_ready"), ("ws1", "owner", "active")])
        let shell = try await loaded()
        let open = try XCTUnwrap(shell.open)
        XCTAssertEqual(shell.workspace?.id, "ws1")
        XCTAssertEqual(open.context.userID, "user-1")
        XCTAssertEqual(open.context.role, .owner)
        XCTAssertNil(ShellTab.inbox.closedState(in: open.context.capabilities))
        XCTAssertEqual(ShellTab.chats.closedState(in: open.context.capabilities), .unsupported)
        XCTAssertNil(ShellTab.more.closedState(in: open.context.capabilities))
        XCTAssertEqual(open.featureFlags, .unavailable(.unsupported))
        XCTAssertTrue(transport.requests("/feature-flags").isEmpty, "flags are not asked for where they are not offered")
    }

    func testAnUnknownCapabilityStateKeepsTheTabClosed() async throws {
        capabilities("ws1", work: "sometimes")
        let shell = try await loaded()
        XCTAssertEqual(ShellTab.tasks.closedState(in: try XCTUnwrap(shell.open).context.capabilities), .unknown("sometimes"))
    }

    func testTheLastUsedWorkspaceOpensAgainAndAnUnreadyOneSaysSo() async throws {
        await (try await loaded()).select("ws2")
        let again = try await loaded()
        XCTAssertEqual(again.workspace?.id, "ws2")

        list([("ws1", "owner", "active"), ("ws2", "member", "suspended")])
        let blocked = try shell()
        await blocked.load()
        guard case .notReady(let workspace) = blocked.phase else { return XCTFail("got \(blocked.phase)") }
        XCTAssertEqual(workspace.status, .suspended)
        XCTAssertNil(blocked.open)
        await blocked.select("ws1")
        XCTAssertEqual(blocked.phase, .ready, "another workspace stays one step away")
    }

    func testSwitchingClosesTheOldWorkspaceAndItsStores() async throws {
        let shell = try await loaded()
        let first = try XCTUnwrap(shell.open)
        let store = first.store { NoteStore($0) }
        XCTAssertTrue(first.store { NoteStore($0) } === store, "one store per feature")

        await shell.select("ws2")
        XCTAssertTrue(store.isClosed)
        XCTAssertEqual(shell.open?.context.workspaceID, "ws2")
        XCTAssertEqual(shell.open?.context.role, .member)
        XCTAssertFalse(shell.open?.store { NoteStore($0) } === store)
        let late = try await store.context.whileCurrent { _ in "late" }
        XCTAssertNil(late, "an answer for the old workspace is dropped")
        let leftover = first.store { NoteStore($0) }
        XCTAssertTrue(leftover.isClosed, "a screen on its way out revives nothing")
    }

    func testOnlyTheLastOfTwoQuickSwitchesOpens() async throws {
        let shell = try await loaded()
        transport.hold("/ws2/capabilities")
        let slow = Task { await shell.select("ws2") }
        try await eventually("the first switch") { transport.waiting("/ws2/capabilities") == 1 }
        await shell.select("ws1")
        transport.release("/ws2/capabilities")
        await slow.value
        XCTAssertEqual(shell.open?.context.workspaceID, "ws1")
        XCTAssertEqual(shell.workspace?.id, "ws1")
        let current = await scopes.current
        XCTAssertEqual(current?.workspaceID, "ws1")
    }

    func testSignOutWhileOpeningLeavesNothingOpen() async throws {
        let shell = try shell()
        transport.hold("/ws1/capabilities")
        let load = Task { await shell.load() }
        try await eventually("the capabilities read") { transport.waiting("/ws1/capabilities") == 1 }
        shell.close()
        transport.release("/ws1/capabilities")
        await load.value
        XCTAssertNil(shell.open)
        XCTAssertTrue(shell.workspaces.isEmpty)
        let current = await scopes.current
        XCTAssertNil(current)
    }

    func testAnotherAccountPurgesTheFirstOnesDataBeforeOpening() async throws {
        await (try await loaded()).select("ws2")
        XCTAssertEqual(purges, 0, "the same person coming back loses nothing")

        me("user-2")
        transport.hold("/workspaces")
        let shell = try shell()
        let load = Task { await shell.load() }
        try await eventually("the workspace read") { transport.waiting("/workspaces") == 1 }
        XCTAssertEqual(purges, 1)
        transport.release("/workspaces")
        await load.value
        XCTAssertEqual(shell.workspace?.id, "ws1", "the last used workspace of someone else is not chosen")
        XCTAssertEqual(shell.open?.context.userID, "user-2")
    }

    func testNoWorkspaceOfflineAndRefusedAreDistinct() async throws {
        list([])
        let empty = try shell()
        await empty.load()
        XCTAssertEqual(empty.phase, .noWorkspace)

        transport.fail("/workspaces", .notConnectedToInternet)
        let offline = try shell()
        await offline.load()
        guard case .failed(let failure) = offline.phase else { return XCTFail("got \(offline.phase)") }
        XCTAssertEqual(failure.kind, .offline)
        XCTAssertNotNil(failure.requestID)

        list([("ws1", "owner", "active")])
        transport.set("/ws1/capabilities", status: 403, WorkSamples.error("forbidden"))
        let refused = try shell()
        await refused.load()
        guard case .failed(let refusal) = refused.phase else { return XCTFail("got \(refused.phase)") }
        XCTAssertTrue(refusal.endsAccess)
        XCTAssertNil(refused.open)
    }

    func testForegroundRefreshReachesOpenStoresOnce() async throws {
        let shell = try await loaded()
        let open = try XCTUnwrap(shell.open)
        let store = open.store { NoteStore($0) }
        transport.hold("/workspaces")
        let first = Task { await shell.refresh() }
        try await eventually("the refresh") { transport.waiting("/workspaces") == 1 }
        let second = Task { await shell.refresh() }
        await Task.yield()
        transport.release("/workspaces")
        await first.value
        await second.value
        XCTAssertEqual(store.refreshes, 1, "a second window joins the refresh under way")
        XCTAssertEqual(open.refreshCount, 1)
        XCTAssertTrue(shell.open === open, "the workspace stays open")
    }

    func testOfflineRefreshKeepsContentAndSaysItIsStale() async throws {
        let shell = try await loaded()
        let store = try XCTUnwrap(shell.open).store { NoteStore($0) }
        transport.fail("/workspaces", .notConnectedToInternet)
        await shell.refresh()
        XCTAssertEqual(shell.phase, .ready)
        XCTAssertEqual(shell.staleFailure?.kind, .offline)
        XCTAssertFalse(store.isClosed)

        list([("ws1", "owner", "active")])
        await shell.refresh()
        XCTAssertNil(shell.staleFailure)
        XCTAssertEqual(store.refreshes, 1)
    }

    func testRefreshAfterLosingTheWorkspaceClosesIt() async throws {
        for (rows, status) in [([("ws2", "member", "active")], 200), ([("ws1", "owner", "active")], 403)] {
            list([("ws1", "owner", "active")])
            capabilities("ws1", work: "on")
            let shell = try await loaded()
            let store = try XCTUnwrap(shell.open).store { NoteStore($0) }
            list(rows)
            if status != 200 { transport.set("/ws1/capabilities", status: status, WorkSamples.error("forbidden")) }
            await shell.refresh()
            guard case .failed(let failure) = shell.phase else { return XCTFail("got \(shell.phase)") }
            XCTAssertTrue(failure.endsAccess)
            XCTAssertTrue(store.isClosed)
            XCTAssertNil(shell.open)
        }
    }

    func testAChangedRoleReplacesStoresThatDoNotAdoptIt() async throws {
        let shell = try await loaded()
        let open = try XCTUnwrap(shell.open)
        let note = open.store { NoteStore($0) }
        let adopting = open.store { AdoptingStore($0) }
        list([("ws1", "viewer", "active")])
        await shell.refresh()
        XCTAssertEqual(open.context.role, .viewer)
        XCTAssertTrue(note.isClosed)
        XCTAssertEqual(open.store { NoteStore($0) }.context.role, .viewer)
        XCTAssertTrue(open.store { AdoptingStore($0) } === adopting)
        XCTAssertEqual(adopting.context.role, .viewer)
        let answer = try await adopting.context.whileCurrent { _ in true }
        XCTAssertEqual(answer, true)
    }

    func testEachCapabilitiesAnswerIsReportedOnceItCounts() async throws {
        var heard: [CapabilityState] = []
        let shell = WorkspaceShell(
            relay: try relay(transport), tokens: SyntheticTokens(), scopes: scopes, defaults: defaults,
            onCapabilities: { heard.append($0.featureFlags.state) })
        await shell.load()
        capabilities("ws1", work: "on", flags: "scope_required")
        await shell.refresh()
        XCTAssertEqual(heard, [.unsupported, .scopeRequired])
    }

    func testFeatureFlagsAreReadOnceWhereOffered() async throws {
        capabilities("ws1", work: "on", flags: "on")
        transport.set("/feature-flags", try XCTUnwrap(JSONSerialization.jsonObject(
            with: ConformanceFixtures.data("fixtures/http/feature-flags-ok.json")) as? [String: Any]))
        let shell = try await loaded()
        let flags = try XCTUnwrap(shell.open).featureFlags
        XCTAssertTrue(flags.isOn("synthetic.feature"))
        XCTAssertFalse(flags.isOn("synthetic.killed"))
        XCTAssertFalse(flags.isOn("never.heard.of"))
        XCTAssertEqual(transport.requests("/feature-flags").count, 1)

        transport.set("/feature-flags", status: 500, WorkSamples.error("internal_error"))
        let failing = try await loaded()
        guard case .failed = failing.open?.featureFlags else { return XCTFail("expected a failure") }
        XCTAssertEqual(failing.open?.featureFlags.isOn("synthetic.feature"), false, "an unread feature is not on")
    }
}

final class RoomsTabTests: XCTestCase {
    func testChatsStayOpenForRoomsWhereAgentChatIsOff() {
        let rooms = WorkspaceCapabilities(contractVersion: "1", features: [
            "chat": .init(state: .off), "collab": .init(state: .on),
        ])
        XCTAssertNil(ShellTab.chats.closedState(in: rooms))
        let neither = WorkspaceCapabilities(contractVersion: "1", features: [
            "chat": .init(state: .off), "collab": .init(state: .scopeRequired),
        ])
        XCTAssertEqual(ShellTab.chats.closedState(in: neither), .off)
    }
}
