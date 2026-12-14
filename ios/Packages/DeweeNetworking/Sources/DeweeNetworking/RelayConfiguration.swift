import Foundation

/// Where the client relay lives, read from build configuration (`ios/Config/*.xcconfig` via the
/// app's Info.plist). Holds no secret.
public struct RelayConfiguration: Equatable, Sendable {
    public enum ConfigurationError: Error, Equatable {
        case missing(key: String)
        case invalidBaseURL(String)
    }

    /// Info.plist key carrying `DEWEE_RELAY_BASE_URL`.
    public static let baseURLInfoKey = "DeweeRelayBaseURL"
    /// Info.plist key carrying `DEWEE_OAUTH_CLIENT_ID`; empty until dewee#4256 registers one.
    public static let clientIDInfoKey = "DeweeOAuthClientID"

    /// Absolute https URL ending in `/api/client/v1`.
    public let baseURL: URL
    /// OAuth client id of this app; empty when no mobile client is registered.
    public let clientID: String

    public init(baseURL: URL, clientID: String) throws {
        guard baseURL.scheme == "https", let host = baseURL.host, !host.isEmpty,
              baseURL.user == nil, baseURL.query == nil, baseURL.fragment == nil else {
            throw ConfigurationError.invalidBaseURL(baseURL.absoluteString)
        }
        self.baseURL = baseURL
        self.clientID = clientID.trimmingCharacters(in: .whitespaces)
    }

    public init(infoDictionary: [String: Any]) throws {
        guard let raw = infoDictionary[Self.baseURLInfoKey] as? String,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ConfigurationError.missing(key: Self.baseURLInfoKey)
        }
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespaces)) else {
            throw ConfigurationError.invalidBaseURL(raw)
        }
        try self.init(baseURL: url, clientID: infoDictionary[Self.clientIDInfoKey] as? String ?? "")
    }

    /// `baseURL` + validated path segments. A segment that could change the path (empty, `.`,
    /// `..`, or containing `/`, `?`, `#`, `%`) is refused rather than encoded.
    public func url(_ segments: [String]) throws -> URL {
        var url = baseURL
        for segment in segments {
            guard !segment.isEmpty, segment != ".", segment != "..",
                  segment.rangeOfCharacter(from: CharacterSet(charactersIn: "/?#%\\")) == nil,
                  segment.unicodeScalars.allSatisfy({ $0.isASCII && !CharacterSet.controlCharacters.contains($0) && $0 != " " }) else {
                throw RelayError.invalidInput("path segment")
            }
            url.appendPathComponent(segment, isDirectory: false)
        }
        return url
    }
}
