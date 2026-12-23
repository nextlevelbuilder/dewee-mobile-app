import DeweeCore
import Foundation

/// The signed-in person and the deletion of their account.
extension RelayClient {
    /// `GET /me`
    public func me(tokens: AccessTokenProviding) async throws -> AccountIdentity {
        try await send(RelayCall(method: "GET", path: ["me"]), tokens: tokens)
    }

    /// `GET /account/deletion`: what a deletion would do, what blocks it, and a pending request.
    public func accountDeletion(tokens: AccessTokenProviding) async throws -> AccountDeletionOverview {
        try await send(RelayCall(method: "GET", path: ["account", "deletion"]), tokens: tokens)
    }

    /// `POST /account/deletion/code`: emails the step-up code.
    public func sendAccountDeletionCode(tokens: AccessTokenProviding) async throws -> AccountDeletionCodeSent {
        try await send(RelayCall(method: "POST", path: ["account", "deletion", "code"]), tokens: tokens)
    }

    /// `POST /account/deletion`. It takes no idempotency key: after an unknown result read
    /// `accountDeletion` before asking again.
    public func requestAccountDeletion(
        _ confirmation: AccountDeletionConfirmation, tokens: AccessTokenProviding
    ) async throws -> AccountDeletionSubmitted {
        let body = try JSONEncoder().encode(confirmation)
        return try await send(RelayCall(method: "POST", path: ["account", "deletion"], body: body), tokens: tokens)
    }

    /// `POST /account/deletion/cancel`
    public func cancelAccountDeletion(tokens: AccessTokenProviding) async throws -> AccountDeletionCancelled {
        try await send(RelayCall(method: "POST", path: ["account", "deletion", "cancel"]), tokens: tokens)
    }
}
