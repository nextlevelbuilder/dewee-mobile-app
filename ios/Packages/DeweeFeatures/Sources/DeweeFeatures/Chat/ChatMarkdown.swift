import Foundation

/// A message split into the blocks a chat shows. This reads untrusted text: it never interprets HTML
/// and never runs or loads anything. Text it does not recognise stays as written.
public indirect enum ChatBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case code(language: String?, code: String)
    case list([ChatListItem])
    case quote([ChatBlock])
    case callout(ChatCallout, title: String?, [ChatBlock])
    case table(header: [String], rows: [[String]])
    case rule
}

public struct ChatListItem: Equatable, Sendable {
    public enum Marker: Equatable, Sendable {
        case bullet
        case number(Int)
        case task(done: Bool)
    }

    public let marker: Marker
    /// 0 for the outermost level.
    public let depth: Int
    public let text: String

    public init(marker: Marker, depth: Int, text: String) {
        self.marker = marker
        self.depth = depth
        self.text = text
    }
}

/// `> [!NOTE]` and its kin. A name this app does not know is an ordinary quote.
public enum ChatCallout: String, CaseIterable, Equatable, Sendable {
    case note, tip, important, warning, caution
}

public enum ChatMarkdown {
    /// Quotes inside quotes deeper than this stay as text.
    static let maximumDepth = 6
    static let maximumColumns = 12

    public static func blocks(_ text: String) -> [ChatBlock] {
        let clean = ChatText.withoutFileTokens(text).replacingOccurrences(of: "\r\n", with: "\n")
        return parse(clean.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), depth: 0)
    }

    private static func parse(_ lines: [String], depth: Int) -> [ChatBlock] {
        var blocks: [ChatBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flush() {
            let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraph = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                index += 1
            } else if let fence = Fence(line) {
                flush()
                blocks.append(readCode(fence, lines, &index))
            } else if let heading = heading(trimmed) {
                flush()
                blocks.append(heading)
                index += 1
            } else if isRule(trimmed) {
                flush()
                blocks.append(.rule)
                index += 1
            } else if trimmed.hasPrefix(">"), depth < maximumDepth {
                flush()
                blocks.append(readQuote(lines, &index, depth: depth))
            } else if let table = readTable(lines, &index) {
                flush()
                blocks.append(table)
            } else if ListLine(line) != nil {
                flush()
                blocks.append(readList(lines, &index))
            } else {
                paragraph.append(line)
                index += 1
            }
        }
        flush()
        return blocks
    }

    // MARK: Code

    private struct Fence {
        let marker: Character
        let length: Int
        let indent: Int
        let language: String?

        init?(_ line: String) {
            indent = line.prefix { $0 == " " }.count
            let rest = line.dropFirst(indent)
            guard let first = rest.first, first == "`" || first == "~" else { return nil }
            marker = first
            length = rest.prefix { $0 == first }.count
            let info = rest.dropFirst(length)
            guard length >= 3, first != "`" || !info.contains("`") else { return nil }
            let word = info.split(whereSeparator: \.isWhitespace).first.map(String.init)
            language = word.flatMap { $0.range(of: #"\A[\w#+.\-]{1,24}\z"#, options: .regularExpression) == nil ? nil : $0 }
        }

        func isClosed(by line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.count >= length && trimmed.allSatisfy { $0 == marker }
        }
    }

    /// A fence that never closes (a reply still arriving) keeps the rest as code.
    private static func readCode(_ fence: Fence, _ lines: [String], _ index: inout Int) -> ChatBlock {
        var code: [String] = []
        index += 1
        while index < lines.count {
            defer { index += 1 }
            if fence.isClosed(by: lines[index]) { break }
            let line = lines[index]
            code.append(String(line.dropFirst(min(fence.indent, line.prefix { $0 == " " }.count))))
        }
        return .code(language: fence.language, code: code.joined(separator: "\n"))
    }

    // MARK: One-line blocks

    private static func heading(_ line: String) -> ChatBlock? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first?.isWhitespace == true else { return nil }
        var text = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
        if let closing = text.range(of: #"(?:^|\s)#+$"#, options: .regularExpression) { text.removeSubrange(closing) }
        return text.isEmpty ? nil : .heading(level: level, text: text)
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    // MARK: Quotes and callouts

    private static func readQuote(_ lines: [String], _ index: inout Int, depth: Int) -> ChatBlock {
        var inner: [String] = []
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(">") else { break }
            let rest = trimmed.dropFirst()
            inner.append(String(rest.first == " " ? rest.dropFirst() : rest))
            index += 1
        }
        if let first = inner.first, let (kind, title) = callout(first) {
            return .callout(kind, title: title, parse(Array(inner.dropFirst()), depth: depth + 1))
        }
        return .quote(parse(inner, depth: depth + 1))
    }

    private static func callout(_ line: String) -> (ChatCallout, String?)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), let end = trimmed.firstIndex(of: "]") else { return nil }
        let name = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<end].lowercased()
        guard let kind = ChatCallout(rawValue: name) else { return nil }
        let title = trimmed[trimmed.index(after: end)...].trimmingCharacters(in: .whitespaces)
        return (kind, title.isEmpty ? nil : title)
    }

    // MARK: Lists

    private struct ListLine {
        let indent: Int
        let marker: ChatListItem.Marker
        let text: String

        init?(_ line: String) {
            let spaces = line.prefix { $0 == " " || $0 == "\t" }
            indent = spaces.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let rest = line.dropFirst(spaces.count)
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            let after: Substring
            if let first = rest.first, "-*+".contains(first) {
                after = rest.dropFirst()
                guard after.first?.isWhitespace == true else { return nil }
                let item = after.trimmingCharacters(in: .whitespaces)
                if item.hasPrefix("[ ] ") {
                    (marker, text) = (.task(done: false), String(item.dropFirst(4)))
                } else if item.lowercased().hasPrefix("[x] ") {
                    (marker, text) = (.task(done: true), String(item.dropFirst(4)))
                } else {
                    (marker, text) = (.bullet, item)
                }
            } else if (1...9).contains(digits.count), let number = Int(digits),
                      let mark = rest.dropFirst(digits.count).first, mark == "." || mark == ")" {
                after = rest.dropFirst(digits.count + 1)
                guard after.first?.isWhitespace == true else { return nil }
                (marker, text) = (.number(number), after.trimmingCharacters(in: .whitespaces))
            } else {
                return nil
            }
        }
    }

    private static func readList(_ lines: [String], _ index: inout Int) -> ChatBlock {
        var items: [ChatListItem] = []
        var indents: [Int] = []
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                // A blank line inside a list stays inside it only when another item follows.
                guard index + 1 < lines.count, ListLine(lines[index + 1]) != nil, !isRule(lines[index + 1].trimmingCharacters(in: .whitespaces)) else { break }
                index += 1
            } else if !isRule(trimmed), let item = ListLine(line) {
                while let last = indents.last, item.indent < last { indents.removeLast() }
                if indents.last.map({ item.indent > $0 }) ?? true { indents.append(item.indent) }
                items.append(ChatListItem(marker: item.marker, depth: min(indents.count - 1, maximumDepth), text: item.text))
                index += 1
            } else if line.first?.isWhitespace == true, Fence(line) == nil, let last = items.popLast() {
                items.append(ChatListItem(marker: last.marker, depth: last.depth, text: last.text + "\n" + trimmed))
                index += 1
            } else {
                break
            }
        }
        return .list(items)
    }

    // MARK: Tables

    private static func readTable(_ lines: [String], _ index: inout Int) -> ChatBlock? {
        guard index + 1 < lines.count, lines[index].contains("|"), isDivider(lines[index + 1]) else { return nil }
        let header = cells(lines[index])
        guard header.count == cells(lines[index + 1]).count, header.count <= maximumColumns else { return nil }
        index += 2
        var rows: [[String]] = []
        while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
            let row = Array(cells(lines[index]).prefix(header.count))
            rows.append(row + Array(repeating: "", count: header.count - row.count))
            index += 1
        }
        return .table(header: header, rows: rows)
    }

    private static func isDivider(_ line: String) -> Bool {
        line.contains("-") && line.contains("|") && cells(line).allSatisfy {
            $0.range(of: #"\A:?-+:?\z"#, options: .regularExpression) != nil
        }
    }

    /// Splits on `|`, except an escaped one or one inside inline code.
    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for character in row {
            if escaped {
                cell += character == "|" ? "|" : "\\\(character)"
                escaped = false
            } else if character == "\\", !inCode {
                escaped = true
            } else if character == "|", !inCode {
                cells.append(cell)
                cell = ""
            } else {
                if character == "`" { inCode.toggle() }
                cell.append(character)
            }
        }
        if escaped { cell.append("\\") }
        cells.append(cell)
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Inline text with its hidden parts (`||like this||`) told apart, so a screen covers them until the
/// person asks to see them.
public enum ChatSpoiler {
    public enum Part: Equatable, Sendable {
        case text(String)
        case hidden(String)
    }

    public static func parts(_ text: String) -> [Part] {
        guard text.contains("||") else { return text.isEmpty ? [] : [.text(text)] }
        var parts: [Part] = []
        var plain = ""
        var rest = Substring(text)
        while let character = rest.first {
            if character == "`" {
                // Code keeps its own bars.
                let run = rest.prefix { $0 == "`" }
                let after = rest.dropFirst(run.count)
                if let end = after.range(of: String(run)) {
                    plain += rest[rest.startIndex..<end.upperBound]
                    rest = rest[end.upperBound...]
                } else {
                    plain += run
                    rest = after
                }
            } else if rest.hasPrefix("||"), let end = rest.dropFirst(2).range(of: "||"),
                      !rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound].allSatisfy(\.isWhitespace) {
                if !plain.isEmpty { parts.append(.text(plain)) }
                plain = ""
                parts.append(.hidden(String(rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound])))
                rest = rest[end.upperBound...]
            } else {
                plain.append(character)
                rest = rest.dropFirst()
            }
        }
        if !plain.isEmpty { parts.append(.text(plain)) }
        return parts
    }

    public static func hasHidden(_ text: String) -> Bool {
        parts(text).contains { if case .hidden = $0 { true } else { false } }
    }

    /// The text with every hidden part replaced (`cover`) or shown (nil).
    public static func text(_ text: String, cover: String?) -> String {
        parts(text).map { part in
            switch part {
            case .text(let plain): plain
            case .hidden(let hidden): cover ?? hidden
            }
        }.joined()
    }
}
