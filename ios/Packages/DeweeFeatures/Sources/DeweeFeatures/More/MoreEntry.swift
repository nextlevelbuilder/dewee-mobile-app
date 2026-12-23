import DeweeCore
import Foundation

/// The workspace screens under More. Only entries the workspace offers this sign-in are listed.
public enum MoreEntry: String, CaseIterable, Hashable, Identifiable, Sendable {
    case search, knowledge, agents, connectors, usage, devices, features

    public var id: Self { self }

    /// What the server reported for this entry here.
    public func state(in context: WorkspaceContext) -> CapabilityState {
        let capabilities = context.capabilities
        switch self {
        case .search: return capabilities.state(of: .search)
        case .knowledge: return capabilities.state(of: .knowledge)
        // Reading the agents one may chat with is part of chat; the `agents` group is about creating them.
        case .agents: return capabilities.state(of: .chat)
        case .connectors: return capabilities.state(of: .connectors)
        case .usage: return capabilities.state(of: .usage)
        case .devices: return capabilities.state(of: .devices)
        case .features:
            // The server answers owners and admins only.
            return context.role.mayManageWorkspace ? capabilities.featureFlags.state : .forbidden
        }
    }

    public static func offered(in context: WorkspaceContext) -> [MoreEntry] {
        allCases.filter { $0.state(in: context).isUsable }
    }

    /// Something is left out only because this sign-in was not given the permission for it.
    public static func needsWiderSignIn(in context: WorkspaceContext) -> Bool {
        allCases.contains { $0.state(in: context) == .scopeRequired }
    }
}
