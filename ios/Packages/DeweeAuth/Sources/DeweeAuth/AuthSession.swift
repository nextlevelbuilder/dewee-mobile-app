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
/// cancelled caller cannot cancel mid-rotation. Once the relay has rotated the token, the new tokens
/// replace the spent ones in memory before anything else can fail; persisting them is retried on the
/// next access if the Keychain refuses (for example before first unlock), so the spent refresh token
/// is never presented again. A result that arrives after sign-out (generation changed) is discarded.
///
/// State changes are published on `stateUpdates` so the UI drops out of the signed-in state when the
/// relay ends the session.
public actor AuthSession: AccessTokenProviding {
    public enum State: Equatable, Sendable {
        case signedOut(SignOutReason?)
        case signedIn
    }

    public private(set) var state: State = .signedOut(nil) {
        didSet { if state != oldValue { stateContinuation.yield(state) } }
    }
    /// Every change of `state`, for one observer (the app model). Keeps only the latest few.
    public nonisolated let stateUpdates: AsyncStream<State>
    private let stateContinuation: AsyncStream<State>.Continuation
    /// True while the current tokens live only in memory because saving them failed. Non-fatal: the
    /// save is retried on the next access; until then a relaunch would need a new sign-in.
    public private(set) var persistencePending = false
    /// Bumped by every sign-in and sign-out; scoped work compares it to drop stale results.
    public private(set) var generation: UInt64 = 0

    private let store: TokenStore
    private let endpoint: TokenEndpoint
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval
    private var credentials: Credentials?
    private var refreshTask: Task<Credentials, Error>?
    /// Access tokens this sign-in had before its current one. A request refused with any other token
    /// belongs to an earlier sign-in.
    private var replacedTokens: Set<String> = []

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
        let (updates, continuation) = AsyncStream.makeStream(of: State.self, bufferingPolicy: .bufferingNewest(4))
        stateUpdates = updates
        stateContinuation = continuation
    }

    deinit { stateContinuation.finish() }

    /// Loads a stored sign-in at launch. Returns whether the person is signed in.
    ///
    /// Only the first sign-in of this process can come from the store. Once one is held, or a sign-in
    /// or sign-out happened, memory is ahead of the store: it may still hold a spent refresh token
    /// (its save was refused) or an ended sign-in (its delete was), and neither may come back.
    @discardableResult
    public func restore() throws -> Bool {
        guard credentials == nil, generation == 0 else { return credentials != nil }
        credentials = try store.load()
        state = credentials == nil ? .signedOut(nil) : .signedIn
        return credentials != nil
    }

    /// Adopts the tokens of a completed sign-in.
    public func signIn(with grant: TokenGrant) throws {
        let fresh = Credentials(grant: grant, receivedAt: now())
        try store.save(fresh)
        refreshTask = nil
        replacedTokens = []
        credentials = fresh
        persistencePending = false
        generation &+= 1
        state = .signedIn
    }

    public func accessToken() async throws -> String {
        guard let current = credentials else { throw AuthError.signedOut }
        if persistencePending { persist(current) }
        if current.accessTokenExpiresAt.timeIntervalSince(now()) > refreshLeeway {
            return current.accessToken
        }
        return try await refreshed().accessToken
    }

    /// The server refused `rejected`, for example because the person ended this sign-in elsewhere. Its
    /// answer to the refresh decides: a new token, or the end of the sign-in.
    public func refreshAfterUnauthorized(rejected: String) async throws -> String {
        guard let current = credentials else { throw AuthError.signedOut }
        if current.accessToken == rejected { return try await refreshed().accessToken }
        guard replacedTokens.contains(rejected) else { throw AuthError.signedOut }
        return try await accessToken()
    }

    /// Joins the in-flight refresh or starts the only one.
    private func refreshed() async throws -> Credentials {
        if let refreshTask { return try await refreshTask.value }
        guard let current = credentials else { throw AuthError.signedOut }
        let startedGeneration = generation
        let task = Task { try await self.performRefresh(using: current.refreshToken, generation: startedGeneration) }
        refreshTask = task
        return try await task.value
    }

    private func performRefresh(using refreshToken: String, generation startedGeneration: UInt64) async throws -> Credentials {
        // Cleared together with the result, so nobody joins a refresh whose token is already in use.
        defer { if generation == startedGeneration { refreshTask = nil } }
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
        // The old refresh token is spent: adopt the new tokens first so it is never presented again,
        // then persist. A failed save is not fatal; it is retried on the next access.
        if let replaced = credentials?.accessToken { replacedTokens.insert(replaced) }
        credentials = fresh
        persist(fresh)
        return fresh
    }

    private func persist(_ fresh: Credentials) {
        do {
            try store.save(fresh)
            persistencePending = false
        } catch {
            persistencePending = true
        }
    }

    /// Signs out locally at once, then asks the relay to revoke the sign-in (best effort: a failed
    /// revoke never keeps the person signed in). Returns whether the relay confirmed.
    @discardableResult
    public func signOut() async -> Bool { await signOutLocally()() }

    /// Signs out on this device only and returns the call that asks the relay to revoke that sign-in,
    /// so a caller can finish its own sign-out before a network answer that may take long.
    public func signOutLocally() -> @Sendable () async -> Bool {
        let refreshToken = credentials?.refreshToken
        endSession(reason: .userSignedOut)
        guard let refreshToken else { return { false } }
        return { [endpoint] in
            do {
                try await endpoint.revoke(token: refreshToken)
                return true
            } catch {
                return false
            }
        }
    }

    private func endSession(reason: SignOutReason) {
        credentials = nil
        refreshTask = nil
        replacedTokens = []
        persistencePending = false
        generation &+= 1
        state = .signedOut(reason)
        // Memory is cleared regardless. If the Keychain delete fails, a later launch may restore the
        // stale item, but its refresh token is already revoked (or the sign-in ended), so the first
        // refresh fails closed with `sessionEnded` and clears it again.
        try? store.clear()
    }
}
