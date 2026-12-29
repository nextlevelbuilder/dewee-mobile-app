import DeweeCore
import Foundation

/// Creating agents and changing their tools and oversight. Each may answer that a person has to
/// approve it first; the same request is then sent again with the same key and `approvalID`.
extension RelayClient {
    /// `POST /workspaces/{id}/agents`
    public func createAgent(
        workspaceID: String, _ draft: AgentDraft, approvalID: String?, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer {
        struct Body: Encodable {
            let name: String
            let agent_description: String?
            let budget_monthly_cents: Int?
            let approval_id: String?
        }
        guard let name = try RelayInput.text(draft.name, "name", maxLength: 100) else { throw RelayError.invalidInput("name") }
        try RelayInput.check(draft.monthlyBudgetCents, in: 0...100_000_000, "budget")
        let body = Body(
            name: name, agent_description: try RelayInput.text(draft.about, "description", maxLength: 2000),
            budget_monthly_cents: draft.monthlyBudgetCents, approval_id: approvalID)
        return try await change(["workspaces", workspaceID, "agents"], body, idempotencyKey, tokens)
    }

    /// `POST …/agents/{agent}/tools` with `validate_only`: what a change would do. It changes nothing.
    public func previewAgentTools(
        workspaceID: String, agent: String, _ edit: ToolPolicyEdit, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> ToolPolicyPreview {
        try await change(
            try agentPath(workspaceID, agent, "tools"), ToolsBody(edit, validateOnly: true), idempotencyKey, tokens)
    }

    /// `POST …/agents/{agent}/tools`
    public func changeAgentTools(
        workspaceID: String, agent: String, _ edit: ToolPolicyEdit, expectedVersion: String, approvalID: String?,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer {
        try await change(
            try agentPath(workspaceID, agent, "tools"),
            ToolsBody(edit, expectedVersion: expectedVersion, approvalID: approvalID), idempotencyKey, tokens)
    }

    /// `POST …/agents/{agent}/oversight`. `expectedHash` "" means "only when nothing is set yet";
    /// nil skips the check and replaces whatever there is.
    public func changeAgentOversight(
        workspaceID: String, agent: String, _ change: OversightChange, expectedHash: String?, approvalID: String?,
        idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AgentChangeAnswer {
        struct Body: Encodable {
            struct Config: Encodable {
                struct Backup: Encodable { let role: String }
                struct Action: Encodable {
                    let action: String
                    let approval: String
                }
                let backup: Backup
                let actions: [Action]?
                let locale: String
            }
            let action: String
            let config: Config?
            let expected_hash: String?
            let approval_id: String?
        }
        let body: Body
        switch change {
        case .set(let reviewers, let askAboutEverything, let locale):
            body = Body(
                action: "set",
                config: .init(
                    backup: .init(role: reviewers.rawValue),
                    actions: askAboutEverything ? [.init(action: "*", approval: "ask")] : nil,
                    locale: ["en", "vi"].contains(locale) ? locale : "en"),
                expected_hash: expectedHash, approval_id: approvalID)
        case .clear:
            body = Body(action: "clear", config: nil, expected_hash: expectedHash, approval_id: approvalID)
        }
        return try await self.change(try agentPath(workspaceID, agent, "oversight"), body, idempotencyKey, tokens)
    }

    private func agentPath(_ workspaceID: String, _ agent: String, _ last: String) throws -> [String] {
        guard agent.range(of: #"\A[a-z0-9][a-z0-9_-]{0,63}\z"#, options: .regularExpression) != nil else {
            throw RelayError.invalidInput("agent")
        }
        return ["workspaces", workspaceID, "agents", agent, last]
    }

    private func change<Body: Encodable, Response: Decodable>(
        _ path: [String], _ body: Body, _ key: String, _ tokens: AccessTokenProviding
    ) async throws -> Response {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try await send(
            RelayCall(method: "POST", path: path, body: try encoder.encode(body), idempotencyKey: key), tokens: tokens)
    }
}

private struct ToolsBody: Encodable {
    var profile: String?
    var deny_add: [String]?
    var deny_remove: [String]?
    var expected_version: String?
    var validate_only: Bool?
    var approval_id: String?

    init(_ edit: ToolPolicyEdit, expectedVersion: String? = nil, approvalID: String? = nil, validateOnly: Bool? = nil) {
        profile = edit.profile
        deny_add = edit.denyAdd.isEmpty ? nil : edit.denyAdd
        deny_remove = edit.denyRemove.isEmpty ? nil : edit.denyRemove
        expected_version = expectedVersion
        approval_id = approvalID
        validate_only = validateOnly
    }
}
