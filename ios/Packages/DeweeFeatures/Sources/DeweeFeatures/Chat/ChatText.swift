import DeweeCore
import Foundation

/// Text of a message as it is shown, copied and quoted.
public enum ChatText {
    /// Removes file tokens from the relay's own file addresses, so a link that opens a file for the
    /// next person who reads it is never shown, copied or reported.
    public static func withoutFileTokens(_ text: String) -> String {
        guard text.contains("ft="), let address = try? NSRegularExpression(pattern: #"/v1/(?:files|media)/[^\t\n\f\r )"'<>]+"#),
              let token = try? NSRegularExpression(pattern: #"([?&])ft=[\w.\-]*(&?)"#) else { return text }
        var result = text
        let matches = address.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var clean = String(result[range])
            for found in token.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).reversed() {
                guard let whole = Range(found.range, in: clean), let lead = Range(found.range(at: 1), in: clean),
                      let rest = Range(found.range(at: 2), in: clean) else { continue }
                clean.replaceSubrange(whole, with: clean[rest].isEmpty ? "" : String(clean[lead]))
            }
            result.replaceSubrange(range, with: clean)
        }
        return result
    }

    /// What "Copy" puts on the pasteboard.
    public static func copied(_ content: String) -> String {
        withoutFileTokens(content).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let maximumQuoteLength = 1000

    /// `content` as a Markdown quote above `draft`. What the person already typed stays.
    static func quoting(_ content: String, above draft: String) -> String {
        let quote = shortened(copied(content), to: maximumQuoteLength)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }
            .joined(separator: "\n")
        return "\(quote)\n\n\(draft)"
    }

    static func shortened(_ text: String, to length: Int) -> String {
        text.count <= length ? text : text.prefix(length).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

/// Where a link in a message may lead. Message text is untrusted, so anything not listed here is
/// shown as plain words and opens nothing.
public enum ChatLink: Equatable, Sendable {
    /// A web page, opened in the browser.
    case web(URL)
    /// A file this very message delivered, opened through the relay.
    case file(ChatFileRef)

    public static func destination(_ raw: String, files: [ChatFileRef] = []) -> ChatLink? {
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target.unicodeScalars.allSatisfy({ $0.value > 0x20 && !(0x7F...0x9F).contains($0.value) && $0 != "\\" }) else { return nil }
        if target.hasPrefix("/") {
            let path = target.split(separator: "?", omittingEmptySubsequences: false).first.map(String.init) ?? target
            return files.first { $0.path == path }.map(ChatLink.file)
        }
        guard let parts = URLComponents(string: target), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = parts.host, !host.isEmpty,
              // `https://bank.example@other.example` reads as one site and opens another.
              parts.user == nil, parts.password == nil, let url = parts.url else { return nil }
        return .web(url)
    }

    /// Whether a link's own text names another site than the one it opens, so the real one is shown.
    public static func hidesTarget(text: String, url: URL) -> Bool {
        var shown = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where shown.hasPrefix(scheme) { shown.removeFirst(scheme.count) }
        shown = String(shown.prefix { !"/?#:".contains($0) })
        guard shown.contains("."), !shown.hasPrefix("."), !shown.hasSuffix("."), !shown.contains(where: \.isWhitespace),
              shown.split(separator: ".").last.map({ $0.count >= 2 && $0.allSatisfy(\.isLetter) }) == true else { return false }
        func bare(_ host: String) -> Substring { host.hasPrefix("www.") ? host.dropFirst(4) : host[...] }
        return bare(shown) != bare(url.host?.lowercased() ?? "")
    }
}
