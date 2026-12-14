import Foundation

/// sRGB color with components in 0...1.
public struct TokenColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Parses `#RRGGBB`, `#RRGGBBAA` and `rgba(r, g, b, a)`; anything else is `nil`.
    public init?(cssValue: String) {
        let value = cssValue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") {
            let hex = String(value.dropFirst())
            guard hex.count == 6 || hex.count == 8, let raw = UInt64(hex, radix: 16) else { return nil }
            let hasAlpha = hex.count == 8
            let shifted = hasAlpha ? raw : (raw << 8) | 0xFF
            self.init(
                red: Double((shifted >> 24) & 0xFF) / 255,
                green: Double((shifted >> 16) & 0xFF) / 255,
                blue: Double((shifted >> 8) & 0xFF) / 255,
                alpha: Double(shifted & 0xFF) / 255
            )
        } else if value.hasPrefix("rgba("), value.hasSuffix(")") {
            let parts = value.dropFirst(5).dropLast().split(separator: ",")
                .map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, let r = parts[0], let g = parts[1], let b = parts[2], let a = parts[3],
                  [r, g, b].allSatisfy({ (0...255).contains($0) }), (0...1).contains(a) else { return nil }
            self.init(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
        } else {
            return nil
        }
    }
}

/// The subset of `shared/tokens/dewee-tokens.json` the native shell consumes: the light ("Giấy")
/// and dark ("Đèn dầu") palettes and the minimum iOS touch target.
public struct DesignTokens: Sendable {
    public let light: [String: TokenColor]
    public let dark: [String: TokenColor]
    public let minimumTouchTargetPoints: Double

    public enum LoadError: Error, Equatable {
        case invalidColor(theme: String, name: String, value: String)
        case missingTheme(String)
        case invalidTouchTarget(String)
        case mismatchedPalettes
    }

    private struct Token: Decodable {
        let value: String
        enum CodingKeys: String, CodingKey { case value = "$value" }
    }

    private struct File: Decodable {
        let color: [String: [String: Token]]
        let touchTarget: [String: Token]
    }

    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        func palette(_ theme: String) throws -> [String: TokenColor] {
            guard let tokens = file.color[theme] else { throw LoadError.missingTheme(theme) }
            var colors: [String: TokenColor] = [:]
            for (name, token) in tokens {
                guard let color = TokenColor(cssValue: token.value) else {
                    throw LoadError.invalidColor(theme: theme, name: name, value: token.value)
                }
                colors[name] = color
            }
            return colors
        }
        light = try palette("light")
        dark = try palette("dark")
        guard Set(light.keys) == Set(dark.keys) else { throw LoadError.mismatchedPalettes }
        let rawTarget = file.touchTarget["minIOS"]?.value ?? ""
        guard rawTarget.hasSuffix("pt"), let points = Double(rawTarget.dropLast(2)), points > 0 else {
            throw LoadError.invalidTouchTarget(rawTarget)
        }
        minimumTouchTargetPoints = points
    }
}
