import DeweeCore
import Foundation

/// The workspace's background work: its state and today's spend, pausing all of it and resuming.
extension RelayClient {
    /// `GET /workspaces/{id}/automation/status`: any member.
    public func automationStatus(workspaceID: String, tokens: AccessTokenProviding) async throws -> AutomationState {
        try await send(RelayCall(method: "GET", path: ["workspaces", workspaceID, "automation", "status"]), tokens: tokens)
    }

    /// `POST …/automation/pause-all`: owners and admins.
    public func pauseAllAutomations(
        workspaceID: String, reason: String? = nil, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AutomationState {
        struct Body: Encodable { let reason: String? }
        let reason = try RelayInput.text(reason, "reason", maxLength: 500)
        return try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "automation", "pause-all"],
            body: try JSONEncoder().encode(Body(reason: reason)), idempotencyKey: idempotencyKey
        ), tokens: tokens)
    }

    /// `POST …/automation/resume`: owners and admins. 409 `workspace_spend_exhausted` while the daily
    /// spending limit is reached.
    public func resumeAutomations(
        workspaceID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AutomationState {
        try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "automation", "resume"],
            body: Data("{}".utf8), idempotencyKey: idempotencyKey
        ), tokens: tokens)
    }
}
