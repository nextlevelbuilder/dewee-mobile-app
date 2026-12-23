import DeweeCore
import Foundation

/// A permission of the client relay that this app uses. `computer` is not among them: the phone only
/// looks at devices, it is not one.
public enum SignInScope: String, CaseIterable, Sendable {
    case workspaces, chat, work, usage, knowledge, connectors, devices, search
    /// Changing workspace features and stopping a task.
    case workspaceControls = "workspace_controls"
}

/// What a sign-in asks for: exactly what the screens of this app read and change, and nothing a
/// server might not know. A server refuses the whole sign-in over one scope it does not know, while
/// a known scope that is turned off is only left out of the grant. Newer scopes are therefore asked
/// for only when that server has shown that it knows them.
///
/// A sign-in made without a scope reports its group as `scope_required`, and the app then asks the
/// person to sign in again.
public enum SignInScopes {
    /// Known to every server that knows the mobile clients.
    public static let base: [SignInScope] = [.workspaces, .chat, .work, .usage, .knowledge, .connectors]

    /// - Parameters:
    ///   - offersSearch: the server's `/meta` says it serves workspace search. The scopes `search` and
    ///     `devices` came with the same or an earlier release.
    ///   - offersWorkspaceControls: a capabilities answer of this server spoke of workspace features.
    public static func request(offersSearch: Bool, offersWorkspaceControls: Bool) -> [SignInScope] {
        guard offersSearch else { return base }
        return base + [.devices, .search] + (offersWorkspaceControls ? [.workspaceControls] : [])
    }
}

/// Remembers per server that it knows the workspace controls. It says nothing about the person, so it
/// outlives the sign-in: the next sign-in is the one that needs it.
public struct KnownWorkspaceControls {
    private let defaults: UserDefaults
    private let key: String

    public init(server: String, defaults: UserDefaults) {
        self.defaults = defaults
        key = "dewee.server.workspaceControls.\(server.lowercased())"
    }

    public var isKnown: Bool { defaults.bool(forKey: key) }

    /// A server that does not know the controls leaves them out of its answer.
    public func note(_ capabilities: WorkspaceCapabilities) {
        guard capabilities.featureFlags.state != .unsupported else { return }
        defaults.set(true, forKey: key)
    }

    /// A server that refused a scope no longer knows all it once showed, for example after it went back to
    /// an earlier release. The next sign-in asks for less instead of being refused every time.
    public func noteFailedSignIn(_ error: Error) {
        guard case SignInError.authorizationDenied("invalid_scope") = error else { return }
        defaults.removeObject(forKey: key)
    }
}
