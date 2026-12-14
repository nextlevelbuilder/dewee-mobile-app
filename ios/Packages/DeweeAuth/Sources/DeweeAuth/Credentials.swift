import Foundation

/// `ClientTokenResponse` from `auth/exchange` and `auth/refresh`.
public struct TokenGrant: Decodable, Equatable, Sendable {
    public let accessToken: String
    public let tokenType: String
    public let expiresIn: Int
    public let refreshToken: String
    public let scope: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
    }

    public enum GrantError: Error, Equatable {
        case unsupportedTokenType
    }

    /// Fails closed: only `Bearer` tokens are accepted, and a missing refresh token is refused so
    /// the old (already spent) one is never reused.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tokenType = try container.decode(String.self, forKey: .tokenType)
        guard tokenType == "Bearer" else { throw GrantError.unsupportedTokenType }
        accessToken = try container.decode(String.self, forKey: .accessToken)
        expiresIn = try container.decode(Int.self, forKey: .expiresIn)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        scope = (try? container.decodeIfPresent(String.self, forKey: .scope)) ?? ""
    }

    public init(accessToken: String, tokenType: String = "Bearer", expiresIn: Int, refreshToken: String, scope: String) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.expiresIn = expiresIn
        self.refreshToken = refreshToken
        self.scope = scope
    }
}

/// What the app keeps for one sign-in. Lives only in `TokenStore` (the Keychain) and in memory.
public struct Credentials: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let accessTokenExpiresAt: Date
    public let scope: String

    public init(accessToken: String, refreshToken: String, accessTokenExpiresAt: Date, scope: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessTokenExpiresAt = accessTokenExpiresAt
        self.scope = scope
    }

    public init(grant: TokenGrant, receivedAt: Date) {
        self.init(
            accessToken: grant.accessToken,
            refreshToken: grant.refreshToken,
            accessTokenExpiresAt: receivedAt.addingTimeInterval(TimeInterval(max(0, grant.expiresIn))),
            scope: grant.scope
        )
    }
}

/// Never print credentials: logs, crash reports and debugger descriptions see only this.
extension Credentials: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Credentials(redacted, expires: \(accessTokenExpiresAt))" }
    public var debugDescription: String { description }
}

extension TokenGrant: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "TokenGrant(redacted, expiresIn: \(expiresIn), scope: \(scope))" }
    public var debugDescription: String { description }
}
