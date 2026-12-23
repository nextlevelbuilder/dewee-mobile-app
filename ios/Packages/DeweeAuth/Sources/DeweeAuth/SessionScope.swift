import Foundation

/// The account and workspace that scoped work (requests, streams, projections) belongs to.
/// A result is applied only while its scope is still current.
public struct SessionScope: Hashable, Sendable {
    public let accountID: String
    public let workspaceID: String
    public let generation: UInt64
}

/// Hands out `SessionScope`s and invalidates all of them at once on sign-out or switch.
///
/// Switching account or workspace bumps the generation, so every in-flight result stamped with the
/// old scope is dropped instead of flashing the previous account's data.
public actor SessionScopeController {
    public private(set) var current: SessionScope?
    private var generation: UInt64 = 0

    public init() {}

    /// Starts a new scope, ending any previous one even for the same account and workspace.
    @discardableResult
    public func activate(accountID: String, workspaceID: String) -> SessionScope {
        generation &+= 1
        let scope = SessionScope(accountID: accountID, workspaceID: workspaceID, generation: generation)
        current = scope
        return scope
    }

    /// Ends the current scope (sign-out, account removed, workspace access lost).
    public func end() {
        generation &+= 1
        current = nil
    }

    /// Ends `scope` and leaves a newer one alone, for work that finds out late that it was superseded.
    public func end(_ scope: SessionScope) {
        if current == scope { end() }
    }

    public func isCurrent(_ scope: SessionScope) -> Bool {
        current == scope
    }

    /// Runs `work` and returns its result only if `scope` is still current when it finishes.
    public func run<T: Sendable>(in scope: SessionScope, _ work: @Sendable () async throws -> T) async throws -> T? {
        guard isCurrent(scope) else { return nil }
        let value = try await work()
        return isCurrent(scope) ? value : nil
    }
}
