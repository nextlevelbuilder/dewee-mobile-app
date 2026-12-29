import DeweeFeatures
import SwiftUI

/// Rows for features whose words live in their own string table: the words arrive already localized.
struct NoteRow: View {
    let title: String
    var message: String?
    var systemImage: String?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(theme.inkSecondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                if let message {
                    Text(verbatim: message)
                        .font(.callout)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
