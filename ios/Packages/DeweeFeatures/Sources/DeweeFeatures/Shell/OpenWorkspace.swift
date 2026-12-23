import DeweeCore
import Foundation
import Observation

/// A feature's state for one open workspace. The shell keeps it while the workspace is open, so it
/// survives leaving the screen, refreshes it when the app comes back, and closes it on a switch or
/// sign-out.
@MainActor
public protocol WorkspaceStore: AnyObject, Sendable {
    /// Reads again without hiding what is shown. Called when the app returns to the foreground.
    func refresh() async
    /// Takes over a changed role or changed capabilities. Return false when the store cannot, and it
    /// is closed and made again.
    func adopt(_ context: WorkspaceContext) -> Bool
    /// The workspace closed: stop work, drop content and ignore late answers.
    func close()
}

extension WorkspaceStore {
    public func adopt(_ context: WorkspaceContext) -> Bool { false }
}

/// The workspace's feature flags, read once for everyone who needs them.
public enum FeatureFlagsState: Equatable, Sendable {
    /// Not readable here: the state of the `feature_flags` capability.
    case unavailable(CapabilityState)
    case loading
    case failed(LoadFailure)
    case loaded(WorkspaceFeatureFlagList)

    /// Whether a feature is known to be on. Anything not read is not on.
    public func isOn(_ id: String) -> Bool {
        guard case .loaded(let list) = self else { return false }
        return list.flags.items.first { $0.id == id }?.effective ?? false
    }
}

/// The one workspace that is open, with its context and every feature store made for it.
@MainActor
@Observable
public final class OpenWorkspace {
    public private(set) var workspace: Workspace
    public private(set) var context: WorkspaceContext
    public internal(set) var featureFlags: FeatureFlagsState
    /// Goes up after each refresh. A screen that holds a `LiveRead` of its own reads again with
    /// `.task(id: open.refreshCount)`.
    public private(set) var refreshCount = 0

    @ObservationIgnored private var stores: [ObjectIdentifier: any WorkspaceStore] = [:]
    @ObservationIgnored private var isClosed = false

    init(workspace: Workspace, context: WorkspaceContext) {
        self.workspace = workspace
        self.context = context
        featureFlags = .loading
    }

    /// The feature's store, made on first use. A later call returns the same one until the workspace
    /// closes, or until the role or capabilities change and the store does not adopt them.
    public func store<Store: WorkspaceStore>(
        _ type: Store.Type = Store.self, make: (WorkspaceContext) -> Store
    ) -> Store {
        // Read outside the cache, so a view that asked is drawn again when the context changes.
        let context = context
        let key = ObjectIdentifier(type)
        if let existing = stores[key] as? Store { return existing }
        let store = make(context)
        // A screen can still be on its way out; its store must not outlive the workspace.
        if isClosed { store.close() } else { stores[key] = store }
        return store
    }

    func update(_ workspace: Workspace, capabilities: WorkspaceCapabilities) {
        let changed = workspace.role != context.role || capabilities != context.capabilities
        self.workspace = workspace
        guard changed else { return }
        let next = context.updated(role: workspace.role, capabilities: capabilities)
        for (key, store) in stores where !store.adopt(next) {
            store.close()
            stores[key] = nil
        }
        context = next
    }

    func refreshStores() async {
        refreshCount += 1
        await withTaskGroup(of: Void.self) { group in
            for store in stores.values {
                group.addTask { await store.refresh() }
            }
        }
    }

    func close() {
        isClosed = true
        stores.values.forEach { $0.close() }
        stores.removeAll()
    }
}
