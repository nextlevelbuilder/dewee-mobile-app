import DeweeCore
import SwiftUI

/// The one-screen question asked before the first message in a workspace leaves the device.
/// "Allow and send" is the default action and sends the message the person already wrote;
/// "Not now" keeps it in the composer and sends nothing.
struct AIConsentView: View {
    let workspaceName: String?
    /// Who the data goes to, when the server says.
    var processor: AIProcessor?
    let allow: () -> Void
    let decline: () -> Void

    @Environment(\.theme) private var theme

    static var explanation: LocalizedStringKey {
        "To reply, Dewee sends what you type in chat and the files you add to the AI model your workspace uses. They can include personal details, such as names or customer information. Both are kept in your workspace's chat history."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "hand.raised")
                    .font(.largeTitle)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                Text("Before Super Agent reads your messages")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let workspaceName {
                    Text("Workspace: \(workspaceName)")
                        .font(.subheadline)
                        .foregroundStyle(theme.inkSecondary)
                }
                Text(Self.explanation)
                    .font(.body)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let processor {
                    AIProcessorNames(processor: processor)
                }
                Text("You can change this at any time in More, under Privacy and AI.")
                    .font(.body)
                    .foregroundStyle(theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: allow) {
                    Text("Allow and send").frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                }
                .filledButton()
                .keyboardShortcut(.defaultAction)
                Button(action: decline) {
                    Text("Not now").frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityHint(Text("Keeps your message without sending it"))
            }
            .padding(24)
        }
        .background(theme.paper)
    }
}
