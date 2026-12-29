import DeweeCore
import DeweeNetworking

/// What the activity log, a trace and the knowledge's names ask of the relay.
public protocol ActivityRelay: Sendable {
    func activity(
        workspaceID: String, from: String?, to: String?, outcome: ActivityOutcome?, actor: String?, action: String?,
        cursor: String?, limit: Int?, tokens: AccessTokenProviding
    ) async throws -> ActivityPage
    func trace(workspaceID: String, traceID: String, tokens: AccessTokenProviding) async throws -> RunTrace
    func knowledgeEntities(
        workspaceID: String, query: String?, limit: Int?, tokens: AccessTokenProviding
    ) async throws -> KnowledgeEntityList
}

extension RelayClient: ActivityRelay {}
