import Foundation

extension String {
    /// Text another system named, on one line and without characters that hide or reorder it.
    public var plainLine: String { withoutHiddenCharacters.trimmingCharacters(in: .whitespaces) }

    /// The same, with the spaces at both ends kept, for pieces that are put together again.
    public var withoutHiddenCharacters: String {
        var scalars = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            case .format: continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
