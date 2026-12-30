import DeweeNetworking

/// What the room screens ask of the relay.
public protocol RoomsRelay: Sendable {
    func room<Response>(
        _ call: RoomCall<Response>, workspaceID: String, tokens: AccessTokenProviding
    ) async throws -> Response
}

extension RelayClient: RoomsRelay {}
