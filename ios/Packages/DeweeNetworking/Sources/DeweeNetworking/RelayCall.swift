import DeweeCore
import Foundation

/// The answer of a route that says nothing more than that it worked (204, or a body to ignore).
public struct EmptyAnswer: Decodable, Equatable, Sendable {
    public init() {}
    public init(from decoder: Decoder) throws {}
}

/// One relay request before its headers.
struct RelayCall {
    let method: String
    let path: [String]
    var query: [URLQueryItem] = []
    var body: Data?
    var contentType = "application/json"
    var accept = "application/json"
    /// Set exactly on the routes whose contract asks for it.
    var idempotencyKey: String?
    var maxResponseBytes = RelayClient.maxJSONBytes
    var timeout: TimeInterval?
    /// The request is not sent again with a renewed token; the refusal is thrown instead.
    var sendsOnce = false
    /// `path` is percent-encoded already.
    var isPathEncoded = false

    func url(_ configuration: RelayConfiguration) throws -> URL {
        let url = try isPathEncoded ? configuration.url(encoded: path) : configuration.url(path)
        guard !query.isEmpty else { return url }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw RelayError.invalidInput("query")
        }
        // Encoded by hand: `queryItems` leaves `+` as it is, which a server reads as a space, and an
        // opaque cursor must arrive unchanged.
        components.percentEncodedQuery = query
            .map { "\(RelayInput.percentEncoded($0.name))=\(RelayInput.percentEncoded($0.value ?? ""))" }
            .joined(separator: "&")
        guard let result = components.url else { throw RelayError.invalidInput("query") }
        return result
    }
}

/// Keys that make a repeated write safe: the same key never acts twice.
public enum IdempotencyKey {
    /// A new key for one action a person confirmed. Keep it, and send it again when that same
    /// action is retried after an unknown result.
    public static func make() -> String { UUID().uuidString.lowercased() }
}

/// Checks on what goes into a request, so a value that cannot be right is refused before sending.
enum RelayInput {
    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
    private static let hexDigits = Set("0123456789ABCDEFabcdef".unicodeScalars)

    static func percentEncoded(_ text: String) -> String {
        text.utf8.reduce(into: "") { result, byte in
            if unreserved.contains(byte) {
                result.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                result += String(format: "%%%02X", Int(byte))
            }
        }
    }

    /// A chat's key as one path segment. The key is opaque, so only what could turn it into another
    /// path is refused; everything else is percent-encoded and arrives unchanged.
    static func sessionKeySegment(_ key: String) throws -> String {
        let scalars = Array(key.unicodeScalars)
        var isValid = !scalars.isEmpty && scalars.count <= 512 && key != "." && key != ".."
        for (index, scalar) in scalars.enumerated() where isValid {
            switch scalar {
            case "/", "\\": isValid = false
            case "%":
                isValid = index + 2 < scalars.count && hexDigits.contains(scalars[index + 1]) && hexDigits.contains(scalars[index + 2])
            default: isValid = scalar.value > 0x1F && !(0x7F...0x9F).contains(scalar.value)
            }
        }
        guard isValid else { throw RelayError.invalidInput("session key") }
        return percentEncoded(key)
    }

    static func query(_ items: [(String, String?)]) -> [URLQueryItem] {
        items.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
    }

    static func checkUUID(_ id: String, _ what: String) throws {
        guard id.utf8.count == 36, UUID(uuidString: id) != nil else { throw RelayError.invalidInput(what) }
    }

    /// Letters, digits and `. _ : -`, never only dots.
    static func checkRecordID(_ id: String, _ what: String, maxLength: Int) throws {
        let allowed = id.utf8.allSatisfy {
            (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0)
                || $0 == 0x2E || $0 == 0x5F || $0 == 0x3A || $0 == 0x2D
        }
        guard (1...maxLength).contains(id.utf8.count), allowed, id.contains(where: { $0 != "." }) else {
            throw RelayError.invalidInput(what)
        }
    }

    static func checkIdempotencyKey(_ key: String) throws {
        guard isPrintable(key, maxLength: 128) else { throw RelayError.invalidInput("idempotency key") }
    }

    /// One to `maxLength` printable ASCII characters without spaces.
    static func isPrintable(_ text: String, maxLength: Int) -> Bool {
        (1...maxLength).contains(text.utf8.count) && text.utf8.allSatisfy { (0x21...0x7E).contains($0) }
    }

    /// A person's own words: trimmed, bounded, and without control characters except line breaks and
    /// tabs. Nil when nothing is left.
    static func text(_ raw: String?, _ what: String, maxLength: Int) throws -> String? {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let isClean = text.unicodeScalars.allSatisfy {
            $0 == "\n" || $0 == "\t" || $0 == "\r" || ($0.value > 0x1F && !(0x7F...0x9F).contains($0.value))
        }
        // The relay counts code points in some places and UTF-16 units in others; hold the stricter.
        guard isClean, text.utf16.count <= maxLength else { throw RelayError.invalidInput(what) }
        return text
    }

    static func check(_ value: Int?, in range: ClosedRange<Int>, _ what: String) throws {
        if let value, !range.contains(value) { throw RelayError.invalidInput(what) }
    }

    static func check(cursor: String?) throws {
        if let cursor, !(1...4096).contains(cursor.utf8.count) { throw RelayError.invalidInput("cursor") }
    }
}
