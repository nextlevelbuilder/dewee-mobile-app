import Foundation

/// Reads the synthetic fixtures under `tests/conformance/` at the repository root.
///
/// Swift Package resources must live inside the package, so the shared fixtures are located from
/// this source file's path instead. Tests run on the build host or a simulator, both of which can
/// read the checkout.
public enum ConformanceFixtures {
    public enum FixtureError: Error, CustomStringConvertible {
        case missing(String)

        public var description: String {
            switch self {
            case .missing(let path): return "Conformance fixture not found: \(path)"
            }
        }
    }

    /// `<repo>/tests/conformance`, derived from `<repo>/ios/Packages/DeweeCore/Sources/DeweeTestSupport/`.
    public static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeweeTestSupport
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // DeweeCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // repo
            .appendingPathComponent("tests/conformance", isDirectory: true)
    }

    /// Raw bytes of `tests/conformance/<relativePath>`.
    public static func data(_ relativePath: String) throws -> Data {
        let url = root.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw FixtureError.missing(url.path)
        }
        return try Data(contentsOf: url)
    }

    /// `<repo>/shared/tokens/dewee-tokens.json`.
    public static func designTokens() throws -> Data {
        let url = root.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/tokens/dewee-tokens.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw FixtureError.missing(url.path)
        }
        return try Data(contentsOf: url)
    }
}
