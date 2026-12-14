import DeweeCore
import Foundation

/// Opens the authorize URL in the system browser and returns the callback URL.
/// Never an embedded WebView (see docs/SECURITY.md).
public protocol WebAuthenticator: Sendable {
    func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL
}

/// Whether this build can sign in against this server.
public enum SignInAvailability: Equatable, Sendable {
    case available(redirectURI: URL)
    /// The server does not list this app's OAuth client (dewee#4256), or the build has none.
    case mobileClientNotEnabled
}

public enum SignInError: Error, Equatable, Sendable {
    case unavailable
    case cancelled
    /// The callback did not match the request (wrong redirect or `state`): possible login CSRF.
    case callbackMismatch
    /// The server redirected back with `error=` (for example `access_denied`, `invalid_scope`).
    case authorizationDenied(String)
}

/// One system-browser PKCE sign-in against the client relay.
public struct SignInFlow: Sendable {
    private let configurationOrigin: URL
    private let clientID: String
    private let redirectURI: String
    private let authenticator: WebAuthenticator
    private let endpoint: TokenEndpoint

    /// - Parameters:
    ///   - relayBaseURL: The relay base; the authorize page is on the same origin.
    ///   - redirectURI: The registered https Universal Link callback, empty when none exists yet.
    public init(relayBaseURL: URL, clientID: String, redirectURI: String, authenticator: WebAuthenticator, endpoint: TokenEndpoint) {
        var origin = URLComponents()
        origin.scheme = relayBaseURL.scheme
        origin.host = relayBaseURL.host
        origin.port = relayBaseURL.port
        self.configurationOrigin = origin.url ?? relayBaseURL
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.authenticator = authenticator
        self.endpoint = endpoint
    }

    /// Available only when the build has a client id and an https redirect, and the server
    /// positively advertises that client. Today no server does, so this reports not enabled.
    public func availability(for meta: RelayMeta) -> SignInAvailability {
        guard meta.advertisesMobileSignIn(clientID: clientID),
              let redirect = URL(string: redirectURI), redirect.scheme == "https", redirect.host?.isEmpty == false else {
            return .mobileClientNotEnabled
        }
        return .available(redirectURI: redirect)
    }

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

    /// Extracts the code from `callback`, checking it is our redirect and our `state`.
    public static func authorizationCode(from callback: URL, redirectURI: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              components.scheme == redirectURI.scheme, components.host == redirectURI.host,
              components.port == redirectURI.port, components.path == redirectURI.path,
              components.fragment == nil else {
            throw SignInError.callbackMismatch
        }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        guard value("state") == expectedState else { throw SignInError.callbackMismatch }
        if let error = value("error") { throw SignInError.authorizationDenied(error) }
        guard let code = value("code"), !code.isEmpty else { throw SignInError.callbackMismatch }
        return code
    }

    /// Runs the whole flow and returns the tokens to hand to `AuthSession.signIn(with:)`.
    public func run(meta: RelayMeta) async throws -> TokenGrant {
        guard case .available(let redirect) = availability(for: meta) else { throw SignInError.unavailable }
        let pkce = try PKCE.generate()
        let state = try PKCE.randomURLSafeString(byteCount: 16)
        let url = try authorizeURL(meta: meta, redirectURI: redirect, pkce: pkce, state: state)
        let callback = try await authenticator.authenticate(authorizeURL: url, redirectURI: redirect)
        let code = try Self.authorizationCode(from: callback, redirectURI: redirect, expectedState: state)
        return try await endpoint.exchange(code: code, verifier: pkce.verifier, redirectURI: redirect.absoluteString)
    }
}
