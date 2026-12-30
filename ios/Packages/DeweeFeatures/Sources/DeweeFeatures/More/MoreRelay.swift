import DeweeCore
import DeweeNetworking
import Foundation

/// What the workspace screens under More ask of the relay.
public protocol MoreRelay: Sendable {
    func usage(
        workspaceID: String, from: String?, to: String?, groupBy: UsageGrouping?, agentID: String?,
        tokens: AccessTokenProviding
    ) async throws -> UsageReport
    func usageCaps(workspaceID: String, tokens: AccessTokenProviding) async throws -> UsageCaps
    func createUsageCap(workspaceID: String, _ input: UsageCapInput, tokens: AccessTokenProviding) async throws -> UsageCapPolicy
    func updateUsageCap(
        workspaceID: String, policyID: String, _ patch: UsageCapPatch, tokens: AccessTokenProviding
    ) async throws -> UsageCapPolicy
    func deleteUsageCap(workspaceID: String, policyID: String, tokens: AccessTokenProviding) async throws
    func usageQuota(workspaceID: String, tokens: AccessTokenProviding) async throws -> UsageQuota
    func agents(workspaceID: String, tokens: AccessTokenProviding) async throws -> AgentList
    func featureFlags(workspaceID: String, tokens: AccessTokenProviding) async throws -> WorkspaceFeatureFlagList
    func setFeatureFlag(
        workspaceID: String, flagID: String, enabled: Bool?, tokens: AccessTokenProviding
    ) async throws -> WorkspaceFeatureFlagResult
    func devices(workspaceID: String, tokens: AccessTokenProviding) async throws -> PairedDeviceList
    func deviceGrants(workspaceID: String, tokens: AccessTokenProviding) async throws -> DeviceGrantList
    func revokeDevice(
        workspaceID: String, deviceID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> PairedDevice
    func revokeDeviceGrant(
        workspaceID: String, grantID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> DeviceGrant
    func knowledgeDocuments(
        workspaceID: String, filter: KnowledgeFilter?, limit: Int?, cursor: String?, tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocumentList
    func knowledgeDocument(
        workspaceID: String, documentID: String, tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocument
    func createKnowledgeDocument(
        workspaceID: String, _ draft: KnowledgeDocumentDraft, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocument
    func searchKnowledge(
        workspaceID: String, query: String, limit: Int?, tokens: AccessTokenProviding
    ) async throws -> KnowledgeSearchResults
    func search(
        workspaceID: String, _ request: WorkspaceSearchRequest, tokens: AccessTokenProviding
    ) async throws -> WorkspaceSearchResults
    func connectors(workspaceID: String, tokens: AccessTokenProviding) async throws -> ConnectorList
}

/// What deleting the account asks of the relay. It belongs to the person, not to a workspace.
public protocol AccountRelay: Sendable {
    func accountDeletion(tokens: AccessTokenProviding) async throws -> AccountDeletionOverview
    func sendAccountDeletionCode(tokens: AccessTokenProviding) async throws -> AccountDeletionCodeSent
    func requestAccountDeletion(
        _ confirmation: AccountDeletionConfirmation, tokens: AccessTokenProviding
    ) async throws -> AccountDeletionSubmitted
    func cancelAccountDeletion(tokens: AccessTokenProviding) async throws -> AccountDeletionCancelled
}

extension RelayClient: MoreRelay, AccountRelay {}
