import Foundation

/// A reply split into prose and fenced code, so code renders monospaced and scrolls sideways while
/// prose keeps inline Markdown (bold, italic, inline code, links).
///
/// Model output is untrusted text: this only splits it, it never interprets HTML or runs anything.
/// An unclosed fence (a reply still streaming) keeps the rest as code, so the layout does not jump
/// when the closing fence arrives.
public enum MarkdownBlock: Equatable, Sendable {
    case prose(String)
    case code(language: String?, code: String)

    public static func split(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var prose: [Substring] = []
        var code: [Substring] = []
        var fence: (marker: String, language: String?)?

        func flushProse() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { blocks.append(.prose(joined)) }
            prose.removeAll()
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let open = fence {
                if trimmed.hasPrefix(open.marker), trimmed.drop(while: { $0 == open.marker.first }).allSatisfy(\.isWhitespace) {
                    blocks.append(.code(language: open.language, code: code.joined(separator: "\n")))
                    code.removeAll()
                    fence = nil
                } else {
                    code.append(line)
                }
            } else if let marker = Self.fenceMarker(trimmed) {
                flushProse()
                let info = trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                let language = info.split(separator: " ").first.map(String.init)
                fence = (marker, language?.isEmpty == false ? language : nil)
            } else {
                prose.append(line)
            }
        }
        if let open = fence {
            blocks.append(.code(language: open.language, code: code.joined(separator: "\n")))
        } else {
            flushProse()
        }
        return blocks
    }

    /// "```" or "~~~" (three or more), as CommonMark fences.
    private static func fenceMarker(_ line: Substring) -> String? {
        for char in ["`", "~"] as [Character] {
            let run = line.prefix(while: { $0 == char })
            if run.count >= 3 {
                // A backtick fence's info string cannot contain a backtick.
                if char == "`", line.dropFirst(run.count).contains("`") { return nil }
                return String(run)
            }
        }
        return nil
    }
}
