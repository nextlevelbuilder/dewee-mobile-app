import DeweeCore
import Foundation

/// Usage, search, knowledge, connected sources, devices, features and activity of a workspace.
extension RelayClient {
    /// `GET /workspaces/{id}/usage`. `from` and `to` go together: UTC dates or RFC 3339 times.
    public func usage(
        workspaceID: String, from: String? = nil, to: String? = nil, groupBy: UsageGrouping? = nil,
        agentID: String? = nil, tokens: AccessTokenProviding
    ) async throws -> UsageReport {
        guard (from == nil) == (to == nil) else { throw RelayError.invalidInput("date range") }
        return try await read(workspaceID, ["usage"], [
            ("from", from), ("to", to), ("group_by", groupBy?.rawValue), ("agent_id", agentID),
        ], tokens)
    }

    /// `GET /workspaces/{id}/usage/caps`
    public func usageCaps(workspaceID: String, tokens: AccessTokenProviding) async throws -> UsageCaps {
        try await read(workspaceID, ["usage", "caps"], [], tokens)
    }

    /// `POST /workspaces/{id}/usage/caps`. Not idempotent: after an unknown outcome, read the caps
    /// before anything else is sent.
    public func createUsageCap(
        workspaceID: String, _ input: UsageCapInput, tokens: AccessTokenProviding
    ) async throws -> UsageCapPolicy {
        guard input.maxTokens != nil || input.maxCostMicros != nil else { throw RelayError.invalidInput("cap limit") }
        let result: UsageCapWriteResult = try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "usage", "caps"], body: try JSONEncoder().encode(input)
        ), tokens: tokens)
        return result.policy
    }

    /// `PATCH /workspaces/{id}/usage/caps/{policyId}`
    public func updateUsageCap(
        workspaceID: String, policyID: String, _ patch: UsageCapPatch, tokens: AccessTokenProviding
    ) async throws -> UsageCapPolicy {
        try RelayInput.checkUUID(policyID, "cap id")
        guard !patch.isEmpty else { throw RelayError.invalidInput("cap change") }
        let result: UsageCapWriteResult = try await send(RelayCall(
            method: "PATCH", path: ["workspaces", workspaceID, "usage", "caps", policyID],
            body: try JSONEncoder().encode(patch)
        ), tokens: tokens)
        return result.policy
    }

    /// `DELETE /workspaces/{id}/usage/caps/{policyId}`
    public func deleteUsageCap(workspaceID: String, policyID: String, tokens: AccessTokenProviding) async throws {
        try RelayInput.checkUUID(policyID, "cap id")
        let _: UsageCapDeleteResult = try await send(RelayCall(
            method: "DELETE", path: ["workspaces", workspaceID, "usage", "caps", policyID]
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/usage/quota`
    public func usageQuota(workspaceID: String, tokens: AccessTokenProviding) async throws -> UsageQuota {
        try await read(workspaceID, ["usage", "quota"], [], tokens)
    }

    /// `POST /workspaces/{id}/search`: a read; the words travel in the body, never in a URL.
    public func search(
        workspaceID: String, _ request: WorkspaceSearchRequest, tokens: AccessTokenProviding
    ) async throws -> WorkspaceSearchResults {
        try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "search"], body: try JSONEncoder().encode(request)
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/knowledge/documents`
    public func knowledgeDocuments(
        workspaceID: String, filter: KnowledgeFilter? = nil, limit: Int? = nil, cursor: String? = nil,
        tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocumentList {
        try RelayInput.check(cursor: cursor)
        return try await read(workspaceID, ["knowledge", "documents"], [
            ("filter", filter?.rawValue), ("limit", limit.map { String(max(1, $0)) }), ("cursor", cursor),
        ], tokens)
    }

    /// `GET /workspaces/{id}/knowledge/documents/{documentId}`
    public func knowledgeDocument(
        workspaceID: String, documentID: String, tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocument {
        try RelayInput.checkUUID(documentID, "document id")
        let envelope: KnowledgeDocumentEnvelope = try await read(workspaceID, ["knowledge", "documents", documentID], [], tokens)
        return envelope.document
    }

    /// `POST /workspaces/{id}/knowledge/documents`: adds one text document. The server chooses its path.
    /// The same request with the same key answers with the first result.
    public func createKnowledgeDocument(
        workspaceID: String, _ draft: KnowledgeDocumentDraft, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> KnowledgeDocument {
        guard RelayInput.isPrintable(draft.agentID, maxLength: 128), draft.isSendable else {
            throw RelayError.invalidInput("document")
        }
        try RelayInput.checkIdempotencyKey(idempotencyKey)
        let envelope: KnowledgeDocumentEnvelope = try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "knowledge", "documents"],
            body: try JSONEncoder().encode(draft), idempotencyKey: idempotencyKey
        ), tokens: tokens)
        return envelope.document
    }

    /// `GET /workspaces/{id}/knowledge/entities`
    public func knowledgeEntities(
        workspaceID: String, query: String? = nil, limit: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> KnowledgeEntityList {
        try await read(workspaceID, ["knowledge", "entities"], [
            ("query", query), ("limit", limit.map { String(max(1, $0)) }),
        ], tokens)
    }

    /// `POST /workspaces/{id}/knowledge/search`: a read.
    public func searchKnowledge(
        workspaceID: String, query: String, limit: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> KnowledgeSearchResults {
        struct Body: Encodable {
            let query: String
            let limit: Int?
        }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(query.unicodeScalars.count) else { throw RelayError.invalidInput("query") }
        return try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "knowledge", "search"],
            body: try JSONEncoder().encode(Body(query: query, limit: limit.map { max(1, $0) }))
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/connectors`
    public func connectors(workspaceID: String, tokens: AccessTokenProviding) async throws -> ConnectorList {
        try await read(workspaceID, ["connectors"], [], tokens)
    }

    /// `GET /workspaces/{id}/devices`
    public func devices(workspaceID: String, tokens: AccessTokenProviding) async throws -> PairedDeviceList {
        try await read(workspaceID, ["devices"], [], tokens)
    }

    /// `GET /workspaces/{id}/devices/grants`
    public func deviceGrants(workspaceID: String, tokens: AccessTokenProviding) async throws -> DeviceGrantList {
        try await read(workspaceID, ["devices", "grants"], [], tokens)
    }

    /// `POST …/devices/{deviceId}/revoke`. It is revoked only when the returned device says so.
    public func revokeDevice(
        workspaceID: String, deviceID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> PairedDevice {
        try RelayInput.checkUUID(deviceID, "device id")
        let envelope: PairedDeviceEnvelope = try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "devices", deviceID, "revoke"],
            body: Data("{}".utf8), idempotencyKey: idempotencyKey
        ), tokens: tokens)
        return envelope.device
    }

    /// `POST …/devices/grants/{grantId}/revoke`. It is revoked only when the returned grant says so.
    public func revokeDeviceGrant(
        workspaceID: String, grantID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> DeviceGrant {
        try RelayInput.checkUUID(grantID, "grant id")
        let envelope: DeviceGrantEnvelope = try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "devices", "grants", grantID, "revoke"],
            body: Data("{}".utf8), idempotencyKey: idempotencyKey
        ), tokens: tokens)
        return envelope.grant
    }

    /// `GET /workspaces/{id}/feature-flags`
    public func featureFlags(workspaceID: String, tokens: AccessTokenProviding) async throws -> WorkspaceFeatureFlagList {
        try await read(workspaceID, ["feature-flags"], [], tokens)
    }

    /// `PUT /workspaces/{id}/feature-flags/{flagId}`; nil goes back to the default. Setting the same
    /// value twice changes nothing, and the route takes no idempotency key.
    public func setFeatureFlag(
        workspaceID: String, flagID: String, enabled: Bool?, tokens: AccessTokenProviding
    ) async throws -> WorkspaceFeatureFlagResult {
        guard flagID.range(of: #"\A[a-z0-9_]{1,64}\z"#, options: .regularExpression) != nil else {
            throw RelayError.invalidInput("feature flag id")
        }
        return try await send(RelayCall(
            method: "PUT", path: ["workspaces", workspaceID, "feature-flags", flagID],
            body: try JSONEncoder().encode(WorkspaceFeatureFlagChange(enabled: enabled))
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/activity`
    public func activity(
        workspaceID: String, from: String? = nil, to: String? = nil, outcome: ActivityOutcome? = nil,
        actor: String? = nil, action: String? = nil, cursor: String? = nil, limit: Int? = nil,
        tokens: AccessTokenProviding
    ) async throws -> ActivityPage {
        guard outcome != .unknown else { throw RelayError.invalidInput("activity outcome") }
        try RelayInput.check(cursor: cursor)
        return try await read(workspaceID, ["activity"], [
            ("from", from), ("to", to), ("outcome", outcome?.rawValue), ("actor", actor), ("action", action),
            ("cursor", cursor), ("limit", limit.map { String(max(1, $0)) }),
        ], tokens)
    }

    /// `GET /workspaces/{id}/traces/{traceId}`
    public func trace(workspaceID: String, traceID: String, tokens: AccessTokenProviding) async throws -> RunTrace {
        try RelayInput.checkUUID(traceID, "trace id")
        let envelope: RunTraceEnvelope = try await read(workspaceID, ["traces", traceID], [], tokens)
        return envelope.trace
    }

    private func read<Response: Decodable>(
        _ workspaceID: String, _ path: [String], _ query: [(String, String?)], _ tokens: AccessTokenProviding
    ) async throws -> Response {
        try await send(
            RelayCall(method: "GET", path: ["workspaces", workspaceID] + path, query: RelayInput.query(query)), tokens: tokens
        )
    }
}
