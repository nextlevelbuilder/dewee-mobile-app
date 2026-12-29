import DeweeCore
import Foundation

/// The four places of the app. Each has one job.
public enum ShellTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case chats, inbox, tasks, more

    public var id: ShellTab { self }

    /// The feature group the tab needs; More works without any.
    public var capability: CapabilityGroup? {
        switch self {
        case .chats: return .chat
        case .inbox, .tasks: return .work
        case .more: return nil
        }
    }

    /// Why the tab is closed in this workspace, or nil when it is open.
    public func closedState(in capabilities: WorkspaceCapabilities) -> CapabilityState? {
        guard let capability else { return nil }
        let state = capabilities.state(of: capability)
        // Group and direct messages are under Chats, and stay open where chat with agents is not.
        if self == .chats, capabilities.state(of: .collab).isUsable { return nil }
        return state.isUsable ? nil : state
    }
}

/// Something another screen can open: a search result, a task or an inbox item leads here.
public enum AppRoute: Hashable, Sendable {
    /// One of the person's own chats.
    case chat(sessionKey: String)
    /// A new chat with one agent.
    case agent(key: String)
    case task(id: String)
    case run(id: String)

    public var tab: ShellTab {
        switch self {
        case .chat, .agent: return .chats
        case .task, .run: return .tasks
        }
    }
}
