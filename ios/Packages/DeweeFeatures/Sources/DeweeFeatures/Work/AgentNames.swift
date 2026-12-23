import DeweeCore
import Foundation
import Observation

/// The names of the workspace's agents, for screens that get only an agent's id or key. Without them
/// a screen shows what the server sent, so a failed read is no failure of the screen.
@MainActor
@Observable
public final class AgentNames: WorkspaceStore {
    private let agents: LiveRead<AgentList>
    private var isClosed = false

    public init(_ context: WorkspaceContext) {
        agents = .agents(in: context)
    }

    /// Nil when the agent is not in the person's list or has no name.
    public func name(of agent: String) -> String? {
        guard !isClosed, !agent.isEmpty, let items = agents.value?.agents.items,
              let match = items.first(where: { $0.id == agent }) ?? items.first(where: { $0.key == agent }) else { return nil }
        let name = match.name.plainLine
        return name.isEmpty ? nil : name
    }

    public func readIfNeeded() async {
        if agents.value == nil, !agents.isLoading { await agents.refresh() }
    }

    public func refresh() async { await agents.refresh() }

    public func close() { isClosed = true }
}
