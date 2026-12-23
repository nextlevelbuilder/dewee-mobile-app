#if os(iOS)
import AuthenticationServices
import UIKit

/// `WebAuthenticator` over `ASWebAuthenticationSession` with an https (Universal Link) callback.
///
/// The https callback API is why the app needs iOS 17.4: the relay does not accept a custom scheme.
@MainActor
public final class SystemWebAuthenticator: NSObject, WebAuthenticator, ASWebAuthenticationPresentationContextProviding {
    public enum AuthenticatorError: Error, Equatable {
        case couldNotStart
    }

    private var session: ASWebAuthenticationSession?

    public override init() {
        super.init()
    }

    public nonisolated func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL {
        try await start(authorizeURL: authorizeURL, redirectURI: redirectURI)
    }

    private func start(authorizeURL: URL, redirectURI: URL) async throws -> URL {
        guard let host = redirectURI.host else { throw AuthenticatorError.couldNotStart }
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
