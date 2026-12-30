import DeweeCore
import Foundation

/// One connector and its reconnect, installed skills, the person's own Google connection and the
/// calendars and tables that came from it.
extension RelayClient {
    /// `GET /workspaces/{id}/connectors/{connectorId}`
    public func connector(workspaceID: String, connectorID: String, tokens: AccessTokenProviding) async throws -> Connector {
        let envelope: ConnectorEnvelope = try await get(
            workspaceID, ["connectors", try checkedConnector(connectorID)], [], tokens)
        return envelope.connector
    }

    /// `POST …/connectors/{connectorId}/reconnect`: owners and admins. It only says where to sign in.
    public func reconnectConnector(
        workspaceID: String, connectorID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> ConnectorReconnect {
        try await send(RelayCall(
            method: "POST",
            path: ["workspaces", workspaceID, "connectors", try checkedConnector(connectorID), "reconnect"],
            body: Data("{}".utf8), idempotencyKey: idempotencyKey
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/installed?kind=skill`
    public func installedSkills(workspaceID: String, tokens: AccessTokenProviding) async throws -> InstalledList {
        try await get(workspaceID, ["installed"], [("kind", "skill")], tokens)
    }

    /// `GET /workspaces/{id}/sources/bindings`
    public func sourceBindings(workspaceID: String, tokens: AccessTokenProviding) async throws -> SourceBindingList {
        try await get(workspaceID, ["sources", "bindings"], [], tokens)
    }

    /// `GET /workspaces/{id}/sources/events`. `from` and `to` are RFC 3339.
    public func sourceEvents(
        workspaceID: String, bindingID: String, from: String? = nil, to: String? = nil, limit: Int? = nil,
        tokens: AccessTokenProviding
    ) async throws -> SourceEvents {
        try RelayInput.checkUUID(bindingID, "source id")
        try RelayInput.check(limit, in: 1...250, "limit")
        return try await get(workspaceID, ["sources", "events"], [
            ("binding", bindingID), ("from", from), ("to", to), ("limit", limit.map(String.init)),
        ], tokens)
    }

    /// `GET /workspaces/{id}/sources/rows`
    public func sourceRows(
        workspaceID: String, bindingID: String, offset: Int, limit: Int, tokens: AccessTokenProviding
    ) async throws -> SourceRows {
        try RelayInput.checkUUID(bindingID, "source id")
        try RelayInput.check(limit, in: 1...1000, "limit")
        return try await get(workspaceID, ["sources", "rows"], [
            ("binding", bindingID), ("offset", String(max(0, offset))), ("limit", String(limit)),
        ], tokens)
    }

    /// `GET /workspaces/{id}/connectors/google`
    public func googleStatus(workspaceID: String, tokens: AccessTokenProviding) async throws -> GoogleStatus {
        try await get(workspaceID, ["connectors", "google"], [], tokens)
    }

    /// `POST …/connectors/google/connect`
    public func connectGoogle(
        workspaceID: String, products: [GoogleProduct], tokens: AccessTokenProviding
    ) async throws -> GoogleConnectStart {
        struct Body: Encodable { let products: [GoogleProduct]? }
        let products = products.filter { $0 != .unknown }
        return try await google(workspaceID, ["connect"], Body(products: products.isEmpty ? nil : products), tokens)
    }

    /// `POST …/connectors/google/confirm`: the same person confirms the account they signed in with.
    public func confirmGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws {
        let _: EmptyAnswer = try await google(workspaceID, ["confirm"], [String: String](), tokens)
    }

    /// `POST …/connectors/google/cancel`
    public func cancelGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws {
        let _: EmptyAnswer = try await google(workspaceID, ["cancel"], [String: String](), tokens)
    }

    /// `DELETE …/connectors/google`
    public func disconnectGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws {
        let _: EmptyAnswer = try await send(
            RelayCall(method: "DELETE", path: ["workspaces", workspaceID, "connectors", "google"]), tokens: tokens)
    }

    /// `POST …/connectors/google/sheets/pick`. `name` is 1–64 of `a-z 0-9 _ -`.
    public func startGoogleSheetPick(
        workspaceID: String, name: String, layout: SheetLayout, tokens: AccessTokenProviding
    ) async throws -> GoogleSheetPickStart {
        struct Body: Encodable {
            let name: String
            let preset: String?
            let columns: [SourceColumn]?
        }
        guard name.range(of: #"\A[a-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil else {
            throw RelayError.invalidInput("source name")
        }
        let body: Body
        switch layout {
        case .stock: body = Body(name: name, preset: "stock", columns: nil)
        case .orders: body = Body(name: name, preset: "orders", columns: nil)
        case .columns(let columns):
            guard (1...50).contains(columns.count), columns.allSatisfy({ !$0.name.isEmpty && $0.type != .unknown }) else {
                throw RelayError.invalidInput("columns")
            }
            body = Body(name: name, preset: nil, columns: columns)
        }
        return try await google(workspaceID, ["sheets", "pick"], body, tokens)
    }

    /// `GET …/connectors/google/sheets/pick/{pickId}`
    public func googleSheetPick(
        workspaceID: String, pickID: String, tokens: AccessTokenProviding
    ) async throws -> GoogleSheetPickStatus {
        try RelayInput.checkUUID(pickID, "pick id")
        return try await get(workspaceID, ["connectors", "google", "sheets", "pick", pickID], [], tokens)
    }

    private func checkedConnector(_ id: String) throws -> String {
        try RelayInput.checkRecordID(id, "connector id", maxLength: 64)
        return id
    }

    private func google<Body: Encodable, Response: Decodable>(
        _ workspaceID: String, _ path: [String], _ body: Body, _ tokens: AccessTokenProviding
    ) async throws -> Response {
        try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "connectors", "google"] + path,
            body: try JSONEncoder().encode(body)
        ), tokens: tokens)
    }

    private func get<Response: Decodable>(
        _ workspaceID: String, _ path: [String], _ query: [(String, String?)], _ tokens: AccessTokenProviding
    ) async throws -> Response {
        try await send(
            RelayCall(method: "GET", path: ["workspaces", workspaceID] + path, query: RelayInput.query(query)),
            tokens: tokens)
    }
}
