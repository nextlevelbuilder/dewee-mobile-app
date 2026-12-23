import DeweeCore
import DeweeNetworking
import Foundation

/// Everything a feature store needs to work for one person in one workspace. A store holds one
/// context for its whole life; switching workspace or signing in again makes a new one.
public struct WorkspaceContext: Sendable {
    public let workspaceID: String
    public let userID: String
    /// Decides what a screen offers. The server checks every request again.
    public let role: WorkspaceRole
    public let capabilities: WorkspaceCapabilities
    public let relay: any WorkspaceRelay
    /// Gives no token once the person signed out or switched workspace, so a call after a read in the
    /// same `whileCurrent` is not sent for the next person or workspace.
    public let tokens: AccessTokenProviding
    private let isStillCurrent: @Sendable () async -> Bool

    /// - Parameter isCurrent: whether this person is still signed in and in this workspace, asked
    ///   around every request; the app answers from the scope it opened for this context.
    public init(
        workspaceID: String, userID: String, role: WorkspaceRole, capabilities: WorkspaceCapabilities,
        relay: any WorkspaceRelay, tokens: AccessTokenProviding, isCurrent: @escaping @Sendable () async -> Bool
    ) {
        self.workspaceID = workspaceID
        self.userID = userID
        self.role = role
        self.capabilities = capabilities
        self.relay = relay
        self.tokens = CurrentTokens(tokens: tokens, isCurrent: isCurrent)
        isStillCurrent = isCurrent
    }

    /// The same person in the same workspace after their role or the workspace's features changed.
    func updated(role: WorkspaceRole, capabilities: WorkspaceCapabilities) -> WorkspaceContext {
        WorkspaceContext(
            workspaceID: workspaceID, userID: userID, role: role, capabilities: capabilities, relay: relay,
            tokens: tokens, isCurrent: isStillCurrent)
    }

    /// Runs `work` and returns its result, or nil when the person signed out or switched workspace
    /// before it finished. A late failure is dropped the same way, so nothing of an earlier
    /// workspace reaches the screen of the next one.
    public func whileCurrent<T: Sendable>(
        _ work: @Sendable (WorkspaceContext) async throws -> T
    ) async throws -> T? {
        guard await isStillCurrent() else { return nil }
        do {
            let value = try await work(self)
            return await isStillCurrent() ? value : nil
        } catch {
            guard await isStillCurrent() else { return nil }
            throw error
        }
    }

    /// Whether to offer decisions on approvals of the whole workspace, not only the person's own.
    public var mayDecideForWorkspace: Bool {
        role.mayDecideForWorkspace && capabilities.state(of: .work).isUsable
    }

    /// Whether to offer stopping `task`. A server without task stopping reports it unsupported.
    public func mayStop(_ task: WorkTask) -> Bool {
        task.mayStop(role: role) && capabilities.state(of: .work, child: "task_stop").isUsable
    }

    public func mayReview(_ task: TeamTask) -> Bool {
        task.mayReview(role: role) && capabilities.state(of: .work, child: "teams").isUsable
    }
}

/// Asks around the token, since a refresh may outlast the sign-in it started in.
private struct CurrentTokens: AccessTokenProviding {
    let tokens: AccessTokenProviding
    let isCurrent: @Sendable () async -> Bool

    func accessToken() async throws -> String {
        try await whileCurrent { try await tokens.accessToken() }
    }

    func refreshAfterUnauthorized(rejected: String) async throws -> String {
        try await whileCurrent { try await tokens.refreshAfterUnauthorized(rejected: rejected) }
    }

    private func whileCurrent(_ ask: () async throws -> String) async throws -> String {
        guard await isCurrent() else { throw CancellationError() }
        let token = try await ask()
        guard await isCurrent() else { throw CancellationError() }
        return token
    }
}

/// What a role lets a screen offer. This is never authorization: the server decides, and a role
/// new to this app offers nothing.
extension WorkspaceRole {
    /// Owners and admins see and decide the workspace's approvals.
    public var mayDecideForWorkspace: Bool {
        switch self {
        case .owner, .admin: return true
        case .operatorRole, .member, .viewer, .unknown: return false
        }
    }

    /// Only owners and admins change workspace features, review team tasks and stop their own tasks.
    public var mayManageWorkspace: Bool { mayDecideForWorkspace }
}
