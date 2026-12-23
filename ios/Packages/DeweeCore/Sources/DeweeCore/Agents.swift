import Foundation

/// An agent the member may chat with, from `GET /workspaces/{id}/agents`.
public struct AgentSummary: Decodable, Equatable, Identifiable, Sendable {
    /// Used in chat and session filters.
    public let key: String
    public let id: String
    public let name: String
    public let status: String
    public let model: String
    public let provider: String
    public let isSuper: Bool

    enum CodingKeys: String, CodingKey {
        case key, id, name, status, model, provider
        case isSuper = "is_super"
    }

    public init(key: String, id: String, name: String, status: String, model: String, provider: String, isSuper: Bool) {
        self.key = key
        self.id = id
        self.name = name
        self.status = status
        self.model = model
        self.provider = provider
        self.isSuper = isSuper
    }
}

public struct AgentList: Decodable, Equatable, Sendable {
    /// The workspace's main agent first.
    public let agents: ReadableList<AgentSummary>
    public let superAgentKey: String

    enum CodingKeys: String, CodingKey {
        case agents
        case superAgentKey = "super_agent_key"
    }
}
