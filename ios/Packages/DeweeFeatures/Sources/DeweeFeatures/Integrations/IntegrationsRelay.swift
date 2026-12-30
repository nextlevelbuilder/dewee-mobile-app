import DeweeCore
import DeweeNetworking

/// What connectors, installed skills, the Google connection and the sources ask of the relay.
public protocol IntegrationsRelay: Sendable {
    func connector(workspaceID: String, connectorID: String, tokens: AccessTokenProviding) async throws -> Connector
    func reconnectConnector(
        workspaceID: String, connectorID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> ConnectorReconnect
    func installedSkills(workspaceID: String, tokens: AccessTokenProviding) async throws -> InstalledList
    func sourceBindings(workspaceID: String, tokens: AccessTokenProviding) async throws -> SourceBindingList
    func sourceEvents(
        workspaceID: String, bindingID: String, from: String?, to: String?, limit: Int?, tokens: AccessTokenProviding
    ) async throws -> SourceEvents
    func sourceRows(
        workspaceID: String, bindingID: String, offset: Int, limit: Int, tokens: AccessTokenProviding
    ) async throws -> SourceRows
    func googleStatus(workspaceID: String, tokens: AccessTokenProviding) async throws -> GoogleStatus
    func connectGoogle(
        workspaceID: String, products: [GoogleProduct], tokens: AccessTokenProviding
    ) async throws -> GoogleConnectStart
    func confirmGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws
    func cancelGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws
    func disconnectGoogle(workspaceID: String, tokens: AccessTokenProviding) async throws
    func startGoogleSheetPick(
        workspaceID: String, name: String, layout: SheetLayout, tokens: AccessTokenProviding
    ) async throws -> GoogleSheetPickStart
    func googleSheetPick(workspaceID: String, pickID: String, tokens: AccessTokenProviding) async throws -> GoogleSheetPickStatus
}

extension RelayClient: IntegrationsRelay {}
