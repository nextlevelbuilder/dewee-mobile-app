import DeweeCore
import Foundation

/// The agents a new chat can be started with.
public enum ChatAgentsState: Equatable, Sendable {
    case loading
    case failed(LoadFailure)
    case loaded([ChatAgentChoice])
}

public struct ChatAgentChoice: Equatable, Identifiable, Sendable {
    /// Nil for the workspace's main agent: the server picks it when a new chat names none.
    public let agentKey: String?
    /// Empty when the server gave no name.
    public let name: String
    public let isSuper: Bool
    let key: String

    public var id: String { key }

    /// The main agent first, then the others in the server's order. An agent without a key a chat
    /// could name is left out.
    static func list(_ list: AgentList) -> [ChatAgentChoice] {
        var seen: Set<String> = []
        let choices = list.agents.items.compactMap { agent -> ChatAgentChoice? in
            guard ChatTurnRequest.isAgentKey(agent.key), seen.insert(agent.key).inserted else { return nil }
            let isSuper = agent.isSuper || agent.key == list.superAgentKey
            return ChatAgentChoice(
                agentKey: isSuper ? nil : agent.key, name: agent.name.trimmingCharacters(in: .whitespacesAndNewlines),
                isSuper: isSuper, key: agent.key)
        }
        return choices.filter(\.isSuper) + choices.filter { !$0.isSuper }
    }
}
