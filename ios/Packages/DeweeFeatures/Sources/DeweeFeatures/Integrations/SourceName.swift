import Foundation

/// The short name a source is known by to agents, made from what the person typed, so nobody has
/// to know which characters are allowed.
public enum SourceName {
    public static func from(_ title: String) -> String? {
        let plain = title.replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var name = ""
        for character in plain {
            if character.isASCII, character.isLetter || character.isNumber {
                name.append(character)
            } else if !name.isEmpty, name.last != "_" {
                name.append("_")
            }
        }
        name = String(name.prefix(64))
        while name.last == "_" { name.removeLast() }
        return name.isEmpty ? nil : name
    }
}
