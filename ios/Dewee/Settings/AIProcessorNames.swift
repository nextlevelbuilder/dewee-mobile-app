import DeweeCore
import DeweeFeatures
import SwiftUI

/// Who the workspace's AI data goes to, in the server's own names. Shown only when the server named
/// them; the app never guesses.
struct AIProcessorNames: View {
    let processor: AIProcessor
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("It is sent to: \(processor.name.plainLine)", tableName: "Controls")
                .foregroundStyle(theme.ink)
            if !processor.fallbackNames.isEmpty {
                Text("If that can't answer, the same data can go to: \(fallbacks)", tableName: "Controls")
                    .foregroundStyle(theme.ink)
            }
            if processor.otherProviders {
                Text("Data can also go to other providers that can't be named here.", tableName: "Controls")
                    .foregroundStyle(theme.ink)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var fallbacks: String {
        processor.fallbackNames.map(\.plainLine).formatted(.list(type: .and))
    }
}
