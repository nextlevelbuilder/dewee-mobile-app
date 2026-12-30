import DeweeCore
import Foundation

/// A permission of the client relay that this app uses. `computer` is not among them: the phone only
/// looks at devices, it is not one.
public enum SignInScope: String, CaseIterable, Sendable {
    case workspaces, chat, work, usage, knowledge, connectors, devices, search
    /// Changing workspace features, stopping a task, and pausing or resuming background work.
    case workspaceControls = "workspace_controls"
    /// Creating agents and changing their tools and oversight.
    case agents
    /// The activity log and traces.
    case activity
    /// Answering setup cards.
    case actions
    /// Reading DevBoxes.
    case devbox
    /// Waking, sleeping and stopping DevBoxes. Only ever asked for together with `devbox`.
    case devboxControl = "devbox_control"
    /// Group and direct messages.
    case collab
    /// Adding documents to Knowledge. Only ever asked for together with `knowledge`.
    case knowledgeWrite = "knowledge_write"
    /// Adding, changing and removing spend caps. Only ever asked for together with `usage`.
    case usageWrite = "usage_write"
}

/// What a sign-in asks for: what the features of this app read and change, and nothing a server might
/// not know. A server refuses the whole sign-in over one scope it does not know, while a known scope
/// that is turned off is only left out of the grant. Newer scopes are therefore asked for only when
/// that server has shown that it knows them: in `/meta`, or, for the scopes `/meta` does not speak
/// of, in a capabilities answer (`KnownServerScopes`).
///
/// A sign-in made without a scope reports its group as `scope_required`, and the app then asks the
/// person to sign in again.
public enum SignInScopes {
    /// Known to every server that knows the mobile clients.
    public static let base: [SignInScope] = [.workspaces, .chat, .work, .usage, .knowledge, .connectors]

    /// - Parameters:
    ///   - supports: what the server's `/meta` says now. `search` and `devices` came with workspace
    ///     search or before it. `collab` is asked for on `collab_mobile` only: a server that says just
    ///     `collab` refuses it from a phone.
    ///   - remembered: the scopes a capabilities answer of this server has shown it knows.
    public static func request(supports: RelayMeta.Supports, remembered: Set<SignInScope>) -> [SignInScope] {
        var scopes = base
        if supports.workspaceSearch {
            scopes += [.devices, .search]
            // A server without search is older than all of these, whatever was remembered of it.
            scopes += [.workspaceControls, .agents, .activity].filter(remembered.contains)
        }
        // Pausing and resuming needs this permission, so a server that serves it knows the scope.
        if supports.automationControls, !scopes.contains(.workspaceControls) { scopes.append(.workspaceControls) }
        if supports.setupActions { scopes.append(.actions) }
        if supports.devbox {
            scopes.append(.devbox)
            if supports.devboxControl { scopes.append(.devboxControl) }
        }
        if supports.collabMobile { scopes.append(.collab) }
        if supports.knowledgeWrite { scopes.append(.knowledgeWrite) }
        if supports.usageWrite { scopes.append(.usageWrite) }
        return scopes
    }
}

/// Remembers per server which of the scopes `/meta` does not speak of it knows. It says nothing about
/// the person, so it outlives the sign-in: the next sign-in is the one that needs it.
public struct KnownServerScopes {
    private let defaults: UserDefaults
    private let server: String

    public init(server: String, defaults: UserDefaults) {
        self.defaults = defaults
        self.server = server.lowercased()
    }

    public var scopes: Set<SignInScope> {
        Set([.workspaceControls, .agents, .activity].filter { defaults.bool(forKey: key($0)) })
    }

    /// A server that does not know a feature leaves it out of its answer. A state this build cannot read
    /// shows nothing either, the same as on Android.
    public func note(_ capabilities: WorkspaceCapabilities) {
        let shown: [(SignInScope, CapabilityState)] = [
            (.workspaceControls, capabilities.featureFlags.state),
            (.agents, capabilities.state(of: .agents)),
            (.activity, capabilities.state(of: .activity)),
        ]
        for (scope, state) in shown {
            if state == .unsupported { continue }
            if case .unknown = state { continue }
            defaults.set(true, forKey: key(scope))
        }
    }

    /// A server that refused a scope no longer knows all it once showed, for example after it went back to
    /// an earlier release. The next sign-in asks for less instead of being refused every time.
    public func noteFailedSignIn(_ error: Error) {
        guard case SignInError.authorizationDenied("invalid_scope") = error else { return }
        for scope in scopes { defaults.removeObject(forKey: key(scope)) }
    }

    private func key(_ scope: SignInScope) -> String {
        // The first of these keys is already on devices under the case's name.
        "dewee.server.\(scope == .workspaceControls ? "workspaceControls" : scope.rawValue).\(server)"
    }
}
