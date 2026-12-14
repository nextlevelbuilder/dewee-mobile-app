import SwiftUI
import UIKit

/// Designed empty, offline and error state: icon, title, plain explanation, at most one action,
/// and an optional request id a person can copy for support.
struct StateView: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var requestID: String?
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(theme.inkSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.body)
                    .foregroundStyle(theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    Button(action: action) {
                        Text(actionTitle).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let requestID {
                    RequestIDLabel(requestID: requestID)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(theme.paper)
    }
}

/// Shows a request id with a copy action, so support can find the exact call.
struct RequestIDLabel: View {
    let requestID: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Request ID: \(requestID)")
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button {
                UIPasteboard.general.string = requestID
            } label: {
                Label("Copy", systemImage: "doc.on.doc").labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Text("Copy request ID"))
        }
    }
}
