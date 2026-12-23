import SwiftUI
import UIKit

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

/// Ids and codes for support, closed until someone asks for them. Empty values are left out.
struct TechnicalDetails: View {
    typealias Row = (name: LocalizedStringKey, value: String)

    private let rows: [Row]
    @Environment(\.theme) private var theme

    init(rows: [Row]) {
        self.rows = rows.filter { !$0.value.isEmpty }
    }

    init(requestID: String) {
        self.init(rows: [("Request ID", requestID)])
    }

    var body: some View {
        if !rows.isEmpty {
            DisclosureGroup("Technical details") {
                ForEach(rows.indices, id: \.self) { index in
                    line(rows[index])
                }
            }
            .font(.footnote)
            .frame(minHeight: theme.minimumTouchTarget)
        }
    }

    private func line(_ row: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name).foregroundStyle(theme.inkSecondary)
                Text(verbatim: row.value)
                    .font(.footnote.monospaced())
                    .foregroundStyle(theme.ink)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            CopyButton(title: "Copy", text: row.value)
        }
    }
}

/// The name of a section with one text in it, and a way to copy that text.
struct CopyHeader: View {
    let title: LocalizedStringKey
    let text: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            CopyButton(title: "Copy", text: text)
        }
    }
}

struct ShowMoreButton: View {
    let isLoading: Bool
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("Show more")
                if isLoading { ProgressView() }
            }
            .frame(minHeight: 44)
        }
        .disabled(isLoading)
    }
}
