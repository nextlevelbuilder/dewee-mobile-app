import SwiftUI

/// The list every screen is made of: grouped the same on a phone and beside another column, with
/// rows whose icon keeps its own column at every text size.
struct ScreenList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        List(content: content)
            .listStyle(.insetGrouped)
            .labelStyle(RowLabelStyle())
            .labeledContentStyle(ValueRowStyle())
    }
}

/// A name and its value as the system lays them out, with a value dark enough to read: the system's
/// secondary gray is too light on a white row for text of this size.
private struct ValueRowStyle: LabeledContentStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        LabeledContent(configuration).foregroundStyle(theme.ink, theme.inkSecondary)
    }
}

/// Icon and text side by side. The system's own style in a list wraps long text under the icon at
/// accessibility text sizes.
private struct RowLabelStyle: LabelStyle {
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.icon
                .foregroundStyle(.tint)
                .frame(minWidth: min(iconWidth, 40))
            configuration.title
        }
    }
}

/// A small status inside a row: the icon stands right before its text.
struct InlineLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

extension View {
    /// The one filled button of a screen, with text that stays readable in light and dark.
    func filledButton(destructive: Bool = false) -> some View {
        modifier(FilledButton(isDestructive: destructive))
    }

    /// Half the screen for a short question, or all of it. At accessibility text sizes half a screen
    /// hides the buttons, so the sheet opens in full.
    func sheetHeights() -> some View {
        modifier(SheetHeights())
    }

    /// The small text under a section, dark enough to read: the system's footer gray is not.
    func footerNote() -> some View {
        modifier(FooterNote())
    }
}

private struct FooterNote: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.foregroundStyle(theme.inkSecondary)
    }
}

private struct SheetHeights: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}

private struct FilledButton: ViewModifier {
    let isDestructive: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if isDestructive {
            content
                .foregroundStyle(isEnabled ? AnyShapeStyle(theme.onDanger) : AnyShapeStyle(.secondary))
                .buttonStyle(.borderedProminent)
                .tint(theme.danger)
        } else {
            content
                .buttonStyle(.borderedProminent)
                .tint(theme.accentFill)
        }
    }
}
