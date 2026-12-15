#if os(iOS)
import AuthenticationServices
import UIKit

/// `WebAuthenticator` over `ASWebAuthenticationSession` with an https (Universal Link) callback.
///
/// The https callback API needs iOS 17.4; on 17.0–17.3 sign-in asks for a system update
/// (`SignInAvailability.systemUpdateRequired`) rather than falling back to a custom scheme the
/// relay does not accept.
@MainActor
public final class SystemWebAuthenticator: NSObject, WebAuthenticator, ASWebAuthenticationPresentationContextProviding {
    public enum AuthenticatorError: Error, Equatable {
        case unsupportedOSVersion
        case couldNotStart
    }

    private var session: ASWebAuthenticationSession?

    /// Whether this OS can return to an https (Universal Link) callback.
    public nonisolated static var supportsHTTPSCallback: Bool {
        if #available(iOS 17.4, *) { return true }
        return false
    }

    public override init() {
        super.init()
    }

    public nonisolated func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL {
        try await start(authorizeURL: authorizeURL, redirectURI: redirectURI)
    }

    private func start(authorizeURL: URL, redirectURI: URL) async throws -> URL {
        guard #available(iOS 17.4, *), let host = redirectURI.host else {
            throw AuthenticatorError.unsupportedOSVersion
        }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authorizeURL,
                callback: .https(host: host, path: redirectURI.path)
            ) { @Sendable [weak self] callback, error in
                Task { @MainActor in self?.session = nil }
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: SignInError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? AuthenticatorError.couldNotStart)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                self.session = nil
                continuation.resume(throwing: AuthenticatorError.couldNotStart)
            }
        }
    }

    public nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
            return window ?? ASPresentationAnchor()
        }
    }
}
#endif
