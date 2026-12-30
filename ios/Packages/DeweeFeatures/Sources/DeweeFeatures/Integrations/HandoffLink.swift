import Foundation

/// A link the server gives to finish something in the system browser. Only an https address without
/// a user name is ever opened.
public enum HandoffLink {
    /// - Parameter pinnedTo: the console origin every console link must have.
    public static func console(_ text: String, pinnedTo origin: URL?) -> URL? {
        guard let origin, let url = https(text), url.host?.lowercased() == origin.host?.lowercased(),
              (url.port ?? 443) == (origin.port ?? 443) else { return nil }
        return url
    }

    /// Google's own consent page.
    public static func googleSignIn(_ text: String) -> URL? {
        guard let url = https(text), url.host?.lowercased() == "accounts.google.com" else { return nil }
        return url
    }

    /// The server's page for choosing a spreadsheet; its origin is the server's own public one.
    public static func https(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
