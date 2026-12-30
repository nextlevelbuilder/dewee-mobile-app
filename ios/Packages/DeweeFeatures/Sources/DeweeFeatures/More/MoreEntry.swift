import DeweeAuth
import DeweeCore
import Foundation

/// The workspace screens under More. Only entries the workspace offers this sign-in are listed.
public enum MoreEntry: String, CaseIterable, Hashable, Identifiable, Sendable {
    case search, knowledge, agents, connectors, sources, skills, devboxes, usage, activity, devices, features

    public var id: Self { self }

    /// What the server reported for this entry here.
    public func state(in context: WorkspaceContext) -> CapabilityState {
        let capabilities = context.capabilities
        switch self {
        case .search: return capabilities.state(of: .search)
        case .knowledge:
            // Someone who may not browse the documents may still add one, or sign in again to do so:
            // the screen says which.
            if capabilities.documentCreate.isUsable || mayAddAfterSigningIn(capabilities) { return .on }
            return capabilities.state(of: .knowledge)
        // Reading the agents one may chat with is part of chat; the `agents` group is about creating them.
        case .agents: return capabilities.state(of: .chat)
        case .connectors: return capabilities.state(of: .connectors)
        case .devboxes: return capabilities.state(of: .devbox)
        case .sources: return capabilities.state(of: .sources)
        case .skills:
            // The server answers those who may manage skills, which by role are owners and admins.
            return context.role.mayManageWorkspace ? capabilities.state(of: .connectors) : .forbidden
        case .activity: return capabilities.state(of: .activity)
        case .usage: return capabilities.state(of: .usage)
        case .devices: return capabilities.state(of: .devices)
        case .features:
            // The server answers owners and admins only.
            return context.role.mayManageWorkspace ? capabilities.featureFlags.state : .forbidden
        }
    }

    private func mayAddAfterSigningIn(_ capabilities: WorkspaceCapabilities) -> Bool {
        capabilities.state(of: .knowledge) == .forbidden && capabilities.documentCreate == .scopeRequired
    }

    /// The permission a sign-in needs for this entry.
    public var scope: SignInScope {
        switch self {
        case .search: return .search
        case .knowledge: return .knowledge
        case .agents: return .chat
        case .connectors, .sources, .skills: return .connectors
        case .devboxes: return .devbox
        case .activity: return .activity
        case .usage: return .usage
        case .devices: return .devices
        case .features: return .workspaceControls
        }
    }

    public static func offered(in context: WorkspaceContext) -> [MoreEntry] {
        allCases.filter { $0.state(in: context).isUsable }
    }

    /// The entries left out only because this sign-in was not given the permission for them.
    public static func needingWiderSignIn(in context: WorkspaceContext) -> [MoreEntry] {
        allCases.filter { $0.state(in: context) == .scopeRequired }
    }
}
