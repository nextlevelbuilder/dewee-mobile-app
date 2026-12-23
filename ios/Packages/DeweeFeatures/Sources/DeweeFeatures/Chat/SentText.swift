import Foundation

/// Compares the text of a message as it was sent with one the chat's history holds. The server may
/// store other spacing or line ends than were typed, and it cuts a message above its size limit and
/// writes a notice after the part it kept; that is still the same message.
enum SentText {
    private static let notice = #"\[System: Message was truncated from [0-9]+ to [0-9]+ characters[^\]]*\]$"#

    static func isSame(_ text: String, _ other: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace) == other.split(whereSeparator: \.isWhitespace)
    }

    /// How much of `sent` the message `stored` holds, `Int.max` for all of it, or nil when it is another
    /// message. A shortened one counts only when the sent text starts with the part that was kept.
    static func keptLength(of sent: String, in stored: String) -> Int? {
        if isSame(stored, sent) { return .max }
        guard stored.hasSuffix("]"), let found = stored.range(of: notice, options: .regularExpression) else { return nil }
        var kept = letters(String(stored.unicodeScalars[..<found.lowerBound]))
        // The cut can go through a letter, which is then stored as unreadable.
        while kept.last == "\u{FFFD}" { kept.removeLast() }
        return !kept.isEmpty && letters(sent).starts(with: kept) ? kept.count : nil
    }

    /// How far two texts are the same from their start, in the measure of `keptLength`.
    static func commonLength(_ text: String, _ other: String) -> Int {
        zip(letters(text), letters(other)).prefix { $0 == $1 }.count
    }

    /// Accents stand by themselves here, so a letter cut from its accent still matches.
    private static func letters(_ text: String) -> [Unicode.Scalar] {
        Array(text.decomposedStringWithCanonicalMapping.unicodeScalars
            .split { $0.properties.isWhitespace }.joined(separator: [" "]))
    }
}
