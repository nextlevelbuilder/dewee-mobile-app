import DeweeNetworking
import Foundation

public enum AuthError: Error, Equatable, Sendable {
    /// No sign-in is held.
    case signedOut
    /// The relay refused the refresh token (rotated token replayed, revoked or expired); the
    /// sign-in is gone everywhere and local credentials were cleared.
    case sessionEnded(requestID: String?)
    /// The refresh could not complete (offline, 5xx, rate limit). Credentials are kept.
    case refreshUnavailable(RelayError)
}

/// Why the session last became signed out, for the UI.
public enum SignOutReason: Equatable, Sendable {
    case userSignedOut
    case sessionEnded
}

/// Owns the current sign-in: hands out access tokens and refreshes them.
///
/// The relay rotates the refresh token on every refresh and treats a second use of a rotated token,
/// even a concurrent legitimate one, as a replay that revokes the whole sign-in. So exactly one
/// refresh is ever in flight: concurrent callers await the same unstructured task, which a
/// cancelled caller cannot cancel mid-rotation. The new tokens are persisted before any caller sees
/// them. A result that arrives after sign-out (generation changed) is discarded.
public actor AuthSession: AccessTokenProviding {
    public enum State: Equatable, Sendable {
        case signedOut(SignOutReason?)
        case signedIn
    }

    public private(set) var state: State = .signedOut(nil)
    /// Bumped by every sign-in and sign-out; scoped work compares it to drop stale results.
    public private(set) var generation: UInt64 = 0

    private let store: TokenStore
    private let endpoint: TokenEndpoint
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval
    private var credentials: Credentials?
    private var refreshTask: Task<Credentials, Error>?

    public init(
        store: TokenStore,
        endpoint: TokenEndpoint,
        refreshLeeway: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.endpoint = endpoint
        self.refreshLeeway = refreshLeeway
        self.now = now
    }

    /// Loads a stored sign-in at launch. Returns whether one exists.
    @discardableResult
    public func restore() throws -> Bool {
        credentials = try store.load()
        state = credentials == nil ? .signedOut(nil) : .signedIn
        return credentials != nil
    }

    /// Adopts the tokens of a completed sign-in.
    public func signIn(with grant: TokenGrant) throws {
        let fresh = Credentials(grant: grant, receivedAt: now())
        try store.save(fresh)
        refreshTask = nil
        credentials = fresh
        generation &+= 1
        state = .signedIn
    }

    public func accessToken() async throws -> String {
        guard let current = credentials else { throw AuthError.signedOut }
        if current.accessTokenExpiresAt.timeIntervalSince(now()) > refreshLeeway {
            return current.accessToken
        }
        return try await refreshed().accessToken
    }

    /// Joins the in-flight refresh or starts the only one.
    private func refreshed() async throws -> Credentials {
        if let refreshTask { return try await refreshTask.value }
        guard let current = credentials else { throw AuthError.signedOut }
        let startedGeneration = generation
        let task = Task { try await self.performRefresh(using: current.refreshToken, generation: startedGeneration) }
        refreshTask = task
        defer { if generation == startedGeneration { refreshTask = nil } }
        return try await task.value
    }

    private func performRefresh(using refreshToken: String, generation startedGeneration: UInt64) async throws -> Credentials {
        let grant: TokenGrant
        do {
            grant = try await endpoint.refresh(refreshToken: refreshToken)
        } catch let error as RelayError {
            // Signed out (or signed in again) meanwhile: this refresh belongs to a finished session.
            guard generation == startedGeneration else { throw AuthError.signedOut }
            if case .server(let status, _, _, _, let requestID) = error, status == 400 || status == 401 {
                endSession(reason: .sessionEnded)
                throw AuthError.sessionEnded(requestID: requestID)
            }
            throw AuthError.refreshUnavailable(error)
        }
        guard generation == startedGeneration else { throw AuthError.signedOut }
        let fresh = Credentials(grant: grant, receivedAt: now())
        // Persist before anyone uses the new access token: the old refresh token is already spent.
        try store.save(fresh)
        credentials = fresh
        return fresh
    }

    /// Signs out locally at once, then asks the relay to revoke the sign-in (best effort: a failed
    /// revoke never keeps the person signed in). Returns whether the relay confirmed.
    @discardableResult
    public func signOut() async -> Bool {
        let refreshToken = credentials?.refreshToken
        endSession(reason: .userSignedOut)
        guard let refreshToken else { return false }
        do {
            try await endpoint.revoke(token: refreshToken)
            return true
        } catch {
            return false
        }
    }

    private func endSession(reason: SignOutReason) {
        credentials = nil
        refreshTask = nil
        generation &+= 1
        state = .signedOut(reason)
        // Memory is cleared regardless. If the Keychain delete fails, a later launch may restore the
        // stale item, but its refresh token is already revoked (or the sign-in ended), so the first
        // refresh fails closed with `sessionEnded` and clears it again.
        try? store.clear()
    }
}
