import DeweeCore
import DeweeNetworking

/// What creating and governing agents asks of the relay.
public protocol AgentsRelay: Sendable {
    func createAgent(
        workspaceID: String, _ draft: AgentDraft, approvalID: String?, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer
    func previewAgentTools(
        workspaceID: String, agent: String, _ edit: ToolPolicyEdit, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> ToolPolicyPreview
    func changeAgentTools(
        workspaceID: String, agent: String, _ edit: ToolPolicyEdit, expectedVersion: String, approvalID: String?,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer
    func changeAgentOversight(
        workspaceID: String, agent: String, _ change: OversightChange, expectedHash: String?, approvalID: String?,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer
}

extension RelayClient: AgentsRelay {}
