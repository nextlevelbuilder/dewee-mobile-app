import DeweeCore
import Foundation

/// Opens the authorize URL in the system browser and returns the callback URL.
/// Never an embedded WebView (see docs/SECURITY.md).
public protocol WebAuthenticator: Sendable {
    func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL
}

/// Whether this build can start a sign-in on this device.
///
/// The server does not advertise mobile sign-in in `GET /meta`; it decides at the authorize step
/// (`error=temporarily_unavailable` while `first_party_clients_mobile` is off) and at the token
/// exchange (`invalid_client` on a release that does not know the client).
public enum SignInAvailability: Equatable, Sendable {
    case available(redirectURI: URL)
    /// The build has no OAuth client id or no https redirect.
    case notConfigured
    /// The https (Universal Link) callback needs iOS 17.4 or later; no custom-scheme fallback.
    case systemUpdateRequired
}

public enum SignInError: Error, Equatable, Sendable {
    case unavailable
    case cancelled
    /// The callback did not match the request (wrong redirect or `state`): possible login CSRF.
    case callbackMismatch
    /// The server redirected back with `error=` (for example `access_denied`, `invalid_scope`, or
    /// `temporarily_unavailable` while the server has mobile sign-in switched off).
    case authorizationDenied(String)
}

/// One system-browser PKCE sign-in against the client relay.
public struct SignInFlow: Sendable {
    private let configurationOrigin: URL
    private let clientID: String
    private let redirectURI: String
    private let authenticator: WebAuthenticator
    private let endpoint: TokenEndpoint
    private let supportsHTTPSCallback: Bool

    /// - Parameters:
    ///   - relayBaseURL: The relay base; the authorize page is on the same origin.
    ///   - redirectURI: The registered https Universal Link callback, empty when the build has none.
    ///   - supportsHTTPSCallback: Whether the system browser sheet can return to an https callback
    ///     on this OS (iOS 17.4 and later).
    public init(
        relayBaseURL: URL, clientID: String, redirectURI: String, authenticator: WebAuthenticator,
        endpoint: TokenEndpoint, supportsHTTPSCallback: Bool = true
    ) {
        var origin = URLComponents()
        origin.scheme = relayBaseURL.scheme
        origin.host = relayBaseURL.host
        origin.port = relayBaseURL.port
        self.configurationOrigin = origin.url ?? relayBaseURL
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.authenticator = authenticator
        self.endpoint = endpoint
        self.supportsHTTPSCallback = supportsHTTPSCallback
    }

    /// Available when the build has a client id and an https redirect and the OS can return to it.
    public var availability: SignInAvailability {
        guard !clientID.isEmpty,
              let redirect = URL(string: redirectURI), redirect.scheme == "https", redirect.host?.isEmpty == false else {
            return .notConfigured
        }
        guard supportsHTTPSCallback else { return .systemUpdateRequired }
        return .available(redirectURI: redirect)
    }

    #if canImport(CryptoKit) && canImport(Security)
    /// The authorize URL for `pkce` and `state`, on the relay's origin at the advertised path.
    public func authorizeURL(meta: RelayMeta, redirectURI: URL, pkce: PKCE, state: String) throws -> URL {
        let path = meta.signIn.authorizePath
        guard path.hasPrefix("/"), !path.hasPrefix("//"),
              var components = URLComponents(url: configurationOrigin, resolvingAgainstBaseURL: false) else {
            throw SignInError.unavailable
        }
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: "workspaces chat"),
        ]
        guard let url = components.url else { throw SignInError.unavailable }
        return url
    }
    #endif

    /// Extracts the code from `callback`, checking it is our redirect and our `state`.
    /// Compares without an early exit, so timing does not reveal how much of `state` matched.
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var difference: UInt8 = 0
        for index in x.indices { difference |= x[index] ^ y[index] }
        return difference == 0
    }

    public static func authorizationCode(from callback: URL, redirectURI: URL, expectedState: String) throws -> String {
        // Strict and identical on both platforms: the raw callback text before `?` must equal the
        // registered redirect exactly (no host case folding, no default port, no path decoding),
        // and a fragment is refused.
        let raw = callback.absoluteString
        let target = raw.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard target == redirectURI.absoluteString, !raw.contains("#"),
              let components = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
            throw SignInError.callbackMismatch
        }
        let items = components.queryItems ?? []
        // A repeated state, code or error is ambiguous (possible injection): refuse it, as Android does.
        for name in ["state", "code", "error"] where items.filter({ $0.name == name }).count > 1 {
            throw SignInError.callbackMismatch
        }
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard let state = value("state"), constantTimeEquals(state, expectedState) else { throw SignInError.callbackMismatch }
        if let error = value("error") { throw SignInError.authorizationDenied(error) }
        guard let code = value("code"), !code.isEmpty else { throw SignInError.callbackMismatch }
        return code
    }

    #if canImport(CryptoKit) && canImport(Security)
    /// Runs the whole flow and returns the tokens to hand to `AuthSession.signIn(with:)`.
    public func run(meta: RelayMeta) async throws -> TokenGrant {
        guard case .available(let redirect) = availability else { throw SignInError.unavailable }
        let pkce = try PKCE.generate()
        let state = try PKCE.randomURLSafeString(byteCount: 16)
        let url = try authorizeURL(meta: meta, redirectURI: redirect, pkce: pkce, state: state)
        let callback = try await authenticator.authenticate(authorizeURL: url, redirectURI: redirect)
        let code = try Self.authorizationCode(from: callback, redirectURI: redirect, expectedState: state)
        return try await endpoint.exchange(code: code, verifier: pkce.verifier, redirectURI: redirect.absoluteString)
    }
    #endif
}
