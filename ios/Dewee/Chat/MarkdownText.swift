import DeweeCore
import SwiftUI
import UIKit

/// Renders a reply: prose with inline Markdown, fenced code monospaced with a copy action.
///
/// Model output is untrusted. Nothing is rendered as HTML, and only `https`/`http` links open (in
/// the system browser); any other scheme is dropped.
struct MarkdownText: View {
    let text: String

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownBlock.split(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let prose):
                    Text(Self.attributed(prose))
                        .font(.body)
                        .foregroundStyle(theme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                case .code(let language, let code):
                    CodeBlockView(language: language, code: code)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return .discarded }
            return .systemAction(url)
        })
    }

    /// Inline Markdown (bold, italic, inline code, links), keeping the text's own line breaks.
    static func attributed(_ prose: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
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
                Button {
                    UIPasteboard.general.string = code
                } label: {
                    Label("Copy code", systemImage: "doc.on.doc")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                }
                .accessibilityLabel(Text("Copy code"))
            }
            .padding(.leading, 12)
            ScrollView(.horizontal) {
                Text(code)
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
