import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Who is signed in, their workspaces, and the one that is open.
///
/// Exactly one workspace is open at a time. Switching, signing out or losing access closes it: its
/// stores end, its scope ends, and an answer still on its way is dropped.
@MainActor
@Observable
public final class WorkspaceShell {
    public enum Phase: Equatable, Sendable {
        case loading
        /// The account belongs to no workspace.
        case noWorkspace
        /// The chosen workspace cannot be worked in now; its status says why.
        case notReady(Workspace)
        case failed(LoadFailure)
        /// `open` holds the workspace.
        case ready
    }

    public private(set) var phase: Phase = .loading
    public private(set) var account: AccountIdentity.User?
    public private(set) var workspaces: [Workspace] = []
    /// The chosen workspace, open or not.
    public private(set) var workspace: Workspace?
    public private(set) var open: OpenWorkspace?
    /// The last refresh failed, so what is on screen may be out of date.
    public private(set) var staleFailure: LoadFailure?

    private let relay: any ShellRelay & WorkspaceRelay
    private let tokens: AccessTokenProviding
    private let scopes: SessionScopeController
    private let defaults: UserDefaults
    private let onAccountChange: @MainActor () -> Void
    private let onCapabilities: @MainActor (String, WorkspaceCapabilities) -> Void

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var scope: SessionScope?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    public static let selectedWorkspaceKey = "dewee.chat.selectedWorkspaceID"
    public static let accountKey = "dewee.account.id"

    /// - Parameter onAccountChange: removes what the previous account left on this device. Called
    ///   before anything of the new account is opened.
    /// - Parameter onCapabilities: hears each capabilities answer before the workspace shows it.
    public init(
        relay: any ShellRelay & WorkspaceRelay, tokens: AccessTokenProviding, scopes: SessionScopeController,
        defaults: UserDefaults = .standard, onAccountChange: @escaping @MainActor () -> Void = {},
        onCapabilities: @escaping @MainActor (String, WorkspaceCapabilities) -> Void = { _, _ in }
    ) {
        self.relay = relay
        self.tokens = tokens
        self.scopes = scopes
        self.defaults = defaults
        self.onAccountChange = onAccountChange
        self.onCapabilities = onCapabilities
    }

    // MARK: Opening

    /// The first load, once however many windows ask. It goes on when the screen that asked goes away.
    public func loadIfNeeded() async {
        guard !hasStarted else { return }
        hasStarted = true
        await Task { await self.load() }.value
    }

    /// Reads the account and its workspaces, then opens the last used one, or the first that can be
    /// worked in. A last used workspace that is not ready stays chosen and says so.
    public func load() async {
        hasStarted = true
        let generation = begin()
        phase = .loading
        await read(generation)
    }

    /// Switches to another workspace. Everything of the previous one is closed first.
    public func select(_ id: String) async {
        guard let chosen = workspaces.first(where: { $0.id == id }), chosen.id != workspace?.id else { return }
        let generation = begin()
        phase = .loading
        await openWorkspace(chosen, generation)
    }

    /// Reads roles, readiness and capabilities again behind what is shown, then refreshes every open
    /// store. The app calls this when it returns to the foreground; "Check again" does too. Calls
    /// made meanwhile join the one under way.
    public func refresh() async {
        if let refreshing { return await refreshing.value }
        guard phase != .loading else { return }
        let task = Task { await self.readAgain() }
        refreshing = task
        await task.value
        if refreshing == task { refreshing = nil }
    }

    /// Ends everything (sign-out). The shell is not used again.
    public func close() {
        _ = begin()
        account = nil
        workspaces = []
        workspace = nil
        phase = .loading
    }

    /// Forgets which account and workspace this device last used, once a sign-in truly ended.
    public static func forget(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: accountKey)
        defaults.removeObject(forKey: selectedWorkspaceKey)
    }

    // MARK: Steps

    /// Closes the open workspace and makes everything still under way late.
    private func begin() -> Int {
        generation += 1
        refreshing = nil
        staleFailure = nil
        open?.close()
        open = nil
        if let scope {
            self.scope = nil
            Task { [scopes] in await scopes.end(scope) }
        }
        return generation
    }

    private func read(_ generation: Int) async {
        do {
            let user = try await relay.me(tokens: tokens).user
            guard generation == self.generation else { return }
            adoptAccount(user)
            let list = try await relay.workspaces(tokens: tokens).workspaces
            guard generation == self.generation else { return }
            workspaces = list
            let saved = defaults.string(forKey: Self.selectedWorkspaceKey)
            guard let chosen = list.first(where: { $0.id == saved })
                ?? list.first(where: \.status.isUsable) ?? list.first else {
                workspace = nil
                phase = .noWorkspace
                return
            }
            await openWorkspace(chosen, generation)
        } catch {
            guard generation == self.generation else { return }
            phase = .failed(LoadFailure(error))
        }
    }

    private func adoptAccount(_ user: AccountIdentity.User) {
        if let previous = defaults.string(forKey: Self.accountKey), previous != user.id {
            defaults.removeObject(forKey: Self.selectedWorkspaceKey)
            onAccountChange()
        }
        defaults.set(user.id, forKey: Self.accountKey)
        account = user
    }

    private func openWorkspace(_ chosen: Workspace, _ generation: Int) async {
        guard let account else { return }
        workspace = chosen
        defaults.set(chosen.id, forKey: Self.selectedWorkspaceKey)
        guard chosen.status.isUsable else {
            phase = .notReady(chosen)
            return
        }
        do {
            let capabilities = try await relay.capabilities(workspaceID: chosen.id, tokens: tokens)
            guard generation == self.generation else { return }
            let scope = await scopes.activate(accountID: account.id, workspaceID: chosen.id)
            guard generation == self.generation else { return await scopes.end(scope) }
            self.scope = scope
            onCapabilities(chosen.id, capabilities)
            let opened = OpenWorkspace(workspace: chosen, context: WorkspaceContext(
                workspaceID: chosen.id, userID: account.id, role: chosen.role, capabilities: capabilities,
                relay: relay, tokens: tokens, isCurrent: { [scopes] in await scopes.isCurrent(scope) }))
            open = opened
            phase = .ready
            await readFeatureFlags(of: opened)
        } catch {
            guard generation == self.generation else { return }
            phase = .failed(LoadFailure(error))
        }
    }

    /// Only asked where the server offers it. A failure leaves every feature not known to be on.
    private func readFeatureFlags(of opened: OpenWorkspace) async {
        let state = opened.context.capabilities.featureFlags.state
        guard state.isUsable else {
            opened.featureFlags = .unavailable(state)
            return
        }
        do {
            let list = try await opened.context.whileCurrent { [relay] in
                try await relay.featureFlags(workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            if let list { opened.featureFlags = .loaded(list) }
        } catch {
            let failure = LoadFailure(error)
            if case .loaded = opened.featureFlags, !failure.endsAccess { return }
            opened.featureFlags = .failed(failure)
        }
    }

    private func readAgain() async {
        let generation = generation
        guard let opened = open else { return await read(begin()) }
        do {
            let list = try await relay.workspaces(tokens: tokens).workspaces
            guard generation == self.generation else { return }
            workspaces = list
            guard let live = list.first(where: { $0.id == opened.workspace.id }) else {
                throw LoadFailure(kind: .notMember)
            }
            workspace = live
            guard live.status.isUsable else {
                _ = begin()
                phase = .notReady(live)
                return
            }
            let capabilities = try await relay.capabilities(workspaceID: live.id, tokens: tokens)
            guard generation == self.generation else { return }
            staleFailure = nil
            onCapabilities(live.id, capabilities)
            opened.update(live, capabilities: capabilities)
            await readFeatureFlags(of: opened)
            guard generation == self.generation else { return }
            await opened.refreshStores()
        } catch {
            guard generation == self.generation else { return }
            let failure = LoadFailure(error)
            if failure.endsAccess {
                _ = begin()
                phase = .failed(failure)
            } else {
                staleFailure = failure
            }
        }
    }
}
