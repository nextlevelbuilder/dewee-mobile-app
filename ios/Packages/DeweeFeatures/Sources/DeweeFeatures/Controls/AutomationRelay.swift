import DeweeCore
import DeweeNetworking

/// What Pause all and Resume ask of the relay.
public protocol AutomationRelay: Sendable {
    func automationStatus(workspaceID: String, tokens: AccessTokenProviding) async throws -> AutomationState
    func pauseAllAutomations(
        workspaceID: String, reason: String?, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AutomationState
    func resumeAutomations(
        workspaceID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> AutomationState
}

extension RelayClient: AutomationRelay {}
