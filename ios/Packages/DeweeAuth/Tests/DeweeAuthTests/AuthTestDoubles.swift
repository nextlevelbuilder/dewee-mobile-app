@testable import DeweeAuth
import DeweeNetworking
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// In-memory `TokenStore` for tests only.
final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    private let lock = NSLock()
    private var stored: Credentials?
    private(set) var saveCount = 0

    init(_ initial: Credentials? = nil) { stored = initial }

    var current: Credentials? { lock.withLock { stored } }

    func load() throws -> Credentials? { lock.withLock { stored } }
    func save(_ credentials: Credentials) throws { lock.withLock { stored = credentials; saveCount += 1 } }
    func clear() throws { lock.withLock { stored = nil } }
}

/// `TokenStore` whose saves fail while `failSaves` is set, like a locked Keychain. Tests only.
final class FlakyTokenStore: TokenStore, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    struct SaveFailed: Error {}
    private let lock = NSLock()
    private var stored: Credentials?
    private var failing = true

    init(_ initial: Credentials?) { stored = initial }

    var current: Credentials? { lock.withLock { stored } }
    func setFailSaves(_ fail: Bool) { lock.withLock { failing = fail } }

    func load() throws -> Credentials? { lock.withLock { stored } }
    func save(_ credentials: Credentials) throws {
        try lock.withLock {
            if failing { throw SaveFailed() }
            stored = credentials
        }
    }
    func clear() throws { lock.withLock { stored = nil } }
}

/// Models the relay's refresh rule: each refresh token works once; presenting a spent one revokes
/// the whole sign-in (401 `token_revoked`), after which every token fails.
actor RotatingRelay: TokenEndpoint {
    enum Mode { case normal, offline, serverError }

    private var live: String
    private var spent: Set<String> = []
    private var revokedFamily = false
    private var counter = 0
    private(set) var refreshCalls = 0
    private(set) var revokedTokens: [String] = []
    var mode: Mode = .normal
    let delay: UInt64

    init(initialRefreshToken: String, delayNanoseconds: UInt64 = 20_000_000) {
        live = initialRefreshToken
        delay = delayNanoseconds
    }

    func setMode(_ mode: Mode) { self.mode = mode }

    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant {
        TokenGrant(accessToken: "dfa_exchanged", expiresIn: 900, refreshToken: live, scope: "workspaces chat")
    }

    func refresh(refreshToken: String) async throws -> TokenGrant {
        refreshCalls += 1
        try await Task.sleep(nanoseconds: delay)
        switch mode {
        case .offline: throw RelayError.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "req-offline")
        case .serverError: throw RelayError.server(status: 503, code: "runtime_unavailable", message: "", retryAfterSeconds: nil, requestID: "req-503")
        case .normal: break
        }
        if revokedFamily || spent.contains(refreshToken) || refreshToken != live {
            revokedFamily = true
            throw RelayError.server(status: 401, code: "token_revoked", message: "The refresh token was already used; sign in again.", retryAfterSeconds: nil, requestID: "req-replay")
        }
        spent.insert(refreshToken)
        counter += 1
        live = "dfr_rotated_\(counter)"
        return TokenGrant(accessToken: "dfa_access_\(counter)", expiresIn: 900, refreshToken: live, scope: "workspaces chat")
    }

    func revoke(token: String) async throws {
        revokedTokens.append(token)
        if mode == .offline { throw RelayError.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "req-offline") }
        revokedFamily = true
    }
}

/// Settable clock for tests.
final class TestClock: @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    private let lock = NSLock()
    private var value: Date
    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { value = start }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

struct ScriptedAuthenticator: WebAuthenticator {
    let respond: @Sendable (URL) -> URL
    func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL { respond(authorizeURL) }
}
