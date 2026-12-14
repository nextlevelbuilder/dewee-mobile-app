import DeweeNetworking
import Foundation

/// The relay's `auth/exchange`, `auth/refresh` and `auth/revoke` routes.
public protocol TokenEndpoint: Sendable {
    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant
    func refresh(refreshToken: String) async throws -> TokenGrant
    func revoke(token: String) async throws
}

/// `TokenEndpoint` over the relay. The mobile client is public (PKCE, no client secret), so no
/// `client_secret` is ever sent; the relay refuses unknown body keys, so only documented keys are.
public struct RelayTokenEndpoint: TokenEndpoint {
    private let client: RelayClient
    private let clientID: String

    public init(client: RelayClient, clientID: String) {
        self.client = client
        self.clientID = clientID
    }

    private struct ExchangeBody: Encodable {
        let grant_type = "authorization_code"
        let code: String
        let code_verifier: String
        let redirect_uri: String
        let client_id: String
    }

    private struct RefreshBody: Encodable {
        let refresh_token: String
        let client_id: String
    }

    private struct RevokeBody: Encodable {
        let token: String
        let token_type_hint = "refresh_token"
        let client_id: String
    }

    private struct RevokeResponse: Decodable {
        let revoked: Bool
    }

    public func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant {
        try await client.postUnauthenticated(
            ["auth", "exchange"],
            body: ExchangeBody(code: code, code_verifier: verifier, redirect_uri: redirectURI, client_id: clientID)
        )
    }

    public func refresh(refreshToken: String) async throws -> TokenGrant {
        try await client.postUnauthenticated(["auth", "refresh"], body: RefreshBody(refresh_token: refreshToken, client_id: clientID))
    }

    public func revoke(token: String) async throws {
        let _: RevokeResponse = try await client.postUnauthenticated(
            ["auth", "revoke"], body: RevokeBody(token: token, client_id: clientID)
        )
    }
}
