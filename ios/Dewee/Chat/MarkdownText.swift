import DeweeCore
import DeweeFeatures
import SwiftUI
import UIKit

/// Renders an answer: headings, lists, quotes, callouts, tables, hidden text, and code with a copy
/// action.
///
/// Model output is untrusted. Nothing is rendered as HTML and no remote image is loaded. Only web
/// links open (in the browser), and links to a file this very message delivered (through the relay).
struct MarkdownText: View {
    let text: String
    var files: [ChatFileRef] = []
    var opener: ChatFileOpener?
    var sessionKey: String?

    var body: some View {
        MarkdownBlocks(blocks: ChatMarkdown.blocks(text), files: files)
            .environment(\.openURL, OpenURLAction { url in
                switch ChatLink.destination(url.absoluteString, files: files) {
                case .web(let page):
                    return .systemAction(page)
                case .file(let file):
                    opener?.open(file, sessionKey: sessionKey)
                    return .handled
                case nil:
                    return .discarded
                }
            })
    }
}

private struct MarkdownBlocks: View {
    let blocks: [ChatBlock]
    let files: [ChatFileRef]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block, files: files)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlockView: View {
    let block: ChatBlock
    let files: [ChatFileRef]

    var body: some View {
        switch block {
        case .paragraph(let text):
            InlineText(text: text, files: files)
        case .heading(let level, let text):
            InlineText(text: text, files: files, font: level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
        case .code(let language, let code):
            CodeBlockView(language: language, code: code)
        case .list(let items):
            ListBlockView(items: items, files: files)
        case .quote(let blocks):
            QuoteBlockView(blocks: blocks, files: files)
        case .callout(let kind, let title, let blocks):
            CalloutView(kind: kind, title: title, blocks: blocks, files: files)
        case .table(let header, let rows):
            TableBlockView(header: header, rows: rows, files: files)
        case .rule:
            Divider()
        }
    }
}

/// One run of prose. Hidden text stays covered, also for VoiceOver, until the person asks for it.
private struct InlineText: View {
    let text: String
    let files: [ChatFileRef]
    var font: Font = .body

    @State private var showsHidden = false
    @Environment(\.theme) private var theme

    var body: some View {
        if ChatSpoiler.hasHidden(text) {
            VStack(alignment: .leading, spacing: 0) {
                prose(ChatSpoiler.text(text, cover: showsHidden ? nil : String(localized: "‹hidden text›")))
                Button {
                    showsHidden.toggle()
                } label: {
                    Text(showsHidden ? "Hide text again" : "Show hidden text")
                        .font(.footnote)
                        .frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.borderless)
            }
        } else {
            prose(text)
        }
    }

    private func prose(_ text: String) -> some View {
        Text(InlineMarkdown.attributed(text, files: files))
            .font(font)
            .foregroundStyle(theme.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Bold, italic, inline code and links, keeping the text's own line breaks.
enum InlineMarkdown {
    static func attributed(_ text: String, files: [ChatFileRef] = []) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        result.imageURL = nil
        let links = result.runs.compactMap { run in run.link.map { (range: run.range, url: $0) } }
        // From the end, so earlier ranges stay valid.
        for link in links.reversed() {
            switch ChatLink.destination(link.url.absoluteString, files: files) {
            case .file:
                break
            case .web(let page):
                let shown = String(result[link.range].characters)
                if let host = page.host, ChatLink.hidesTarget(text: shown, url: page) {
                    result.insert(AttributedString(" (\(host))"), at: link.range.upperBound)
                }
            case nil:
                result[link.range].link = nil
            }
        }
        return result
    }
}

private struct ListBlockView: View {
    let items: [ChatListItem]
    let files: [ChatFileRef]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(item.marker)
                    InlineText(text: item.text, files: files)
                }
                .padding(.leading, CGFloat(item.depth) * 16)
            }
        }
    }

    @ViewBuilder private func marker(_ marker: ChatListItem.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•").accessibilityHidden(true)
        case .number(let number):
            Text(verbatim: "\(number).").monospacedDigit()
        case .task(let done):
            Image(systemName: done ? "checkmark.square" : "square")
                .accessibilityLabel(done ? Text("Done") : Text("Not done"))
        }
    }
}

private struct QuoteBlockView: View {
    let blocks: [ChatBlock]
    let files: [ChatFileRef]
    @Environment(\.theme) private var theme

    var body: some View {
        MarkdownBlocks(blocks: blocks, files: files)
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(theme.inkSecondary).frame(width: 3)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Quote"))
    }
}

private struct CalloutView: View {
    let kind: ChatCallout
    let title: String?
    let blocks: [ChatBlock]
    let files: [ChatFileRef]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                if let title { Text(InlineMarkdown.attributed(title)) } else { Text(kind.title) }
            } icon: {
                Image(systemName: kind.systemImage).accessibilityLabel(Text(kind.title))
            }
            .font(.headline)
            .foregroundStyle(kind.color(theme))
            if !blocks.isEmpty { MarkdownBlocks(blocks: blocks, files: files) }
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).stroke(kind.color(theme), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct TableBlockView: View {
    let header: [String]
    let rows: [[String]]
    let files: [ChatFileRef]
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, title in
                        cell(title).bold().accessibilityAddTraits(.isHeader)
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, value in
                            cell(value).accessibilityLabel(label(value, column: column))
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Table"))
    }

    private func cell(_ value: String) -> Text {
        Text(InlineMarkdown.attributed(ChatSpoiler.text(value, cover: String(localized: "‹hidden text›")), files: files))
            .foregroundStyle(theme.ink)
    }

    /// Read out of its row, a value needs the name of its column.
    private func label(_ value: String, column: Int) -> Text {
        guard header.indices.contains(column), !header[column].isEmpty else { return cell(value) }
        return Text(verbatim: "\(String(InlineMarkdown.attributed(header[column]).characters)): ") + cell(value)
    }
}

private struct CodeBlockView: View {
    let language: String?
    let code: String

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? String(localized: "Code"))
                    .font(.caption.monospaced())
                    .foregroundStyle(theme.inkSecondary)
                Spacer()
                CopyButton(title: "Copy code", text: code)
            }
            .padding(.leading, 12)
            ScrollView(.horizontal) {
                Text(verbatim: code)
                    .font(.callout.monospaced())
                    .foregroundStyle(theme.ink)
                    .textSelection(.enabled)
                    .padding([.horizontal, .bottom], 12)
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Code"))
    }
}

/// Copies a text and says so for a moment, on screen and to VoiceOver.
struct CopyButton: View {
    let title: LocalizedStringKey
    let text: String

    @State private var copies = 0
    @State private var justCopied = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            justCopied = true
            copies += 1
            AccessibilityNotification.Announcement(String(localized: "Copied")).post()
        } label: {
            Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
        .task(id: copies) {
            guard justCopied else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { justCopied = false }
        }
    }
}
