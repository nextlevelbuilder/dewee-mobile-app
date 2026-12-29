import SwiftUI

/// Designed empty, offline and error state: icon, title, plain explanation, at most one action,
/// and an optional request id a person can copy for support.
struct StateView: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var requestID: String?
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?
    /// The string catalog of the title, message and action; nil is the app's own.
    var table: String?

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(theme.inkSecondary)
                    .accessibilityHidden(true)
                Text(title, tableName: table)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message, tableName: table)
                    .font(.body)
                    .foregroundStyle(theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    Button(action: action) {
                        Text(actionTitle, tableName: table).frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                    }
                    .filledButton()
                }
                if let requestID {
                    RequestIDLabel(requestID: requestID)
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        // The same page as the lists this stands in for or beside.
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// Shows a request id with a copy action, so support can find the exact call.
struct RequestIDLabel: View {
    let requestID: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Request ID: \(requestID)")
                .font(.footnote.monospaced())
                .foregroundStyle(theme.inkSecondary)
                .textSelection(.enabled)
            CopyButton(title: "Copy request ID", text: requestID)
        }
    }
}
