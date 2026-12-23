// The hash and the system random source come from Apple frameworks. Elsewhere this package builds
// without sign-in rather than with a substitute.
#if canImport(CryptoKit) && canImport(Security)
import CryptoKit
import Foundation
import Security

/// Proof Key for Code Exchange with the S256 method (RFC 7636). The relay accepts only S256.
public struct PKCE: Equatable, Sendable {
    public enum PKCEError: Error, Equatable {
        case invalidVerifier
        case randomFailure
    }

    public let verifier: String
    public let challenge: String
    public let method = "S256"

    /// A fresh verifier of 32 random bytes (43 base64url characters), per RFC 7636 §4.1.
    public static func generate() throws -> PKCE {
        try PKCE(verifier: randomURLSafeString(byteCount: 32))
    }

    /// Wraps a known verifier; it must be 43–128 characters of `[A-Za-z0-9-._~]`.
    public init(verifier: String) throws {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard (43...128).contains(verifier.count),
              verifier.unicodeScalars.allSatisfy(allowed.contains) else {
            throw PKCEError.invalidVerifier
        }
        self.verifier = verifier
        self.challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Base64url without padding of `byteCount` bytes from the system CSPRNG.
    public static func randomURLSafeString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            throw PKCEError.randomFailure
        }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
#endif
