import DeweeCore
import Foundation

/// How a connector is doing, in the few cases a person can act on.
public enum ConnectorHealth: Equatable, Sendable {
    case connected
    /// Switched on; the server reports no health for it.
    case on
    case off
    case pending
    /// Someone has to connect the account, connect it again or agree to what it may do.
    case needsConnecting, needsReconnecting, needsConsent
    /// It can send, but the server cannot tell whether messages arrive.
    case receivingUnverified
    /// A status this app does not know. Never read as healthy.
    case unknown

    public var needsAttention: Bool {
        switch self {
        case .needsConnecting, .needsReconnecting, .needsConsent, .receivingUnverified, .unknown: return true
        case .connected, .on, .off, .pending: return false
        }
    }
}

extension Connector {
    public var health: ConnectorHealth {
        guard enabled, status != "disabled" else { return .off }
        if needsReconnect { return status == "authorization_required" ? .needsConnecting : .needsReconnecting }
        switch status {
        case "connected": return .connected
        case "enabled": return .on
        case "pending": return .pending
        case "authorization_required": return .needsConnecting
        case "reauthorization_required": return .needsReconnecting
        case "awaiting_consent": return .needsConsent
        case "inbound_unverifiable": return .receivingUnverified
        default: return .unknown
        }
    }
}

extension LiveRead where Value == ConnectorList {
    public static func connectors(in context: WorkspaceContext) -> LiveRead<ConnectorList> {
        LiveRead(context) { try await $0.relay.connectors(workspaceID: $0.workspaceID, tokens: $0.tokens) }
    }
}

extension LiveRead where Value == AgentList {
    /// The agents the person may chat with.
    public static func agents(in context: WorkspaceContext) -> LiveRead<AgentList> {
        LiveRead(context) { try await $0.relay.agents(workspaceID: $0.workspaceID, tokens: $0.tokens) }
    }
}

extension LiveRead where Value == KnowledgeDocument {
    public static func document(_ id: String, in context: WorkspaceContext) -> LiveRead<KnowledgeDocument> {
        LiveRead(context) {
            try await $0.relay.knowledgeDocument(workspaceID: $0.workspaceID, documentID: id, tokens: $0.tokens)
        }
    }
}
