import SwiftUI

private struct OpensBesideKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The list stands beside the screen it opens, so a row changes that screen and stays marked.
    var opensBeside: Bool {
        get { self[OpensBesideKey.self] }
        set { self[OpensBesideKey.self] = newValue }
    }
}

/// A row that opens a screen: pushed over the list on a phone, shown beside it on a wide window.
struct StepLink<RowLabel: View>: View {
    let step: ShellStep
    @ViewBuilder let label: () -> RowLabel
    @Environment(\.opensBeside) private var opensBeside
    @Environment(\.theme) private var theme
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        if opensBeside {
            Button {
                navigator.choose(step)
            } label: {
                label().foregroundStyle(theme.ink)
            }
            .listRowBackground(isChosen ? theme.accent.opacity(0.16) : nil)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        } else {
            NavigationLink(value: step, label: label)
        }
    }

    private var isChosen: Bool { navigator.chosen(in: step.tab) == step }
}
