import DeweeCore
import SwiftUI
import UIKit

/// Colors from `shared/tokens/dewee-tokens.json` (bundled as a resource), resolving light "Giấy" or
/// dark "Đèn dầu" per trait. If the bundle file is missing or invalid, system colors are used so the
/// app stays legible, and `isFromTokens` reports it (checked by a unit test).
struct Theme {
    let isFromTokens: Bool
    let paper: Color
    let surface: Color
    let ink: Color
    let inkSecondary: Color
    let accent: Color
    /// Behind white text. In the dark it is deeper than `accent`, which is made to be read as text.
    let accentFill: Color
    let warning: Color
    let danger: Color
    /// Text on a `danger` fill.
    let onDanger: Color
    let minimumTouchTarget: CGFloat

    static let system = Theme(
        isFromTokens: false, paper: Color(uiColor: .systemBackground), surface: Color(uiColor: .secondarySystemBackground),
        ink: .primary, inkSecondary: .secondary, accent: .accentColor, accentFill: .accentColor, warning: .orange,
        danger: .red, onDanger: .white, minimumTouchTarget: 44
    )

    static func bundled(_ bundle: Bundle = .main) -> Theme {
        guard let url = bundle.url(forResource: "dewee-tokens", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let tokens = try? DesignTokens(data: data) else {
            return .system
        }
        return Theme(tokens: tokens) ?? .system
    }

    init?(tokens: DesignTokens) {
        func color(_ name: String) -> Color? {
            guard let light = tokens.light[name], let dark = tokens.dark[name] else { return nil }
            return Color(uiColor: UIColor { traits in
                let c = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
            })
        }
        guard let paper = color("paper"), let surface = color("surface"), let ink = color("ink"),
              let ink2 = color("ink2"), let accent = color("accent"), let warning = color("warningInk"),
              let accentFill = color("accentPrimaryFill"), let danger = color("danger"),
              let onDanger = color("accentContrast") else { return nil }
        self.init(
            isFromTokens: true, paper: paper, surface: surface, ink: ink, inkSecondary: ink2,
            accent: accent, accentFill: accentFill, warning: warning, danger: danger, onDanger: onDanger,
            minimumTouchTarget: tokens.minimumTouchTargetPoints
        )
    }

    private init(
        isFromTokens: Bool, paper: Color, surface: Color, ink: Color, inkSecondary: Color, accent: Color, accentFill: Color,
        warning: Color, danger: Color, onDanger: Color, minimumTouchTarget: CGFloat
    ) {
        self.isFromTokens = isFromTokens
        self.paper = paper
        self.surface = surface
        self.ink = ink
        self.inkSecondary = inkSecondary
        self.accent = accent
        self.accentFill = accentFill
        self.warning = warning
        self.danger = danger
        self.onDanger = onDanger
        self.minimumTouchTarget = minimumTouchTarget
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.system
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
