import Foundation

/// A string enum from the relay whose set may grow. A value this app does not know, or one of the
/// wrong type, decodes to `unknown`, which never makes anything usable.
public protocol WireEnum: RawRepresentable, Decodable, Hashable, Sendable where RawValue == String {
    static var unknown: Self { get }
}

extension WireEnum {
    public init(from decoder: Decoder) throws {
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self = raw.flatMap(Self.init(rawValue:)) ?? .unknown
    }

    public init(wire raw: String?) {
        self = raw.flatMap(Self.init(rawValue:)) ?? .unknown
    }
}

/// A list whose unreadable rows are left out and counted, so one bad row never hides the others and
/// a screen can still say that something is missing.
public struct ReadableList<Element: Decodable & Equatable & Sendable>: Decodable, Equatable, Sendable {
    public let items: [Element]
    public let unreadableCount: Int

    public init(_ items: [Element], unreadableCount: Int = 0) {
        self.items = items
        self.unreadableCount = unreadableCount
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        var unreadable = 0
        while !container.isAtEnd {
            let row = try container.decode(Row.self)
            if let value = row.value { items.append(value) } else { unreadable += 1 }
        }
        self.items = items
        unreadableCount = unreadable
    }

    private struct Row: Decodable {
        let value: Element?
        init(from decoder: Decoder) throws { value = try? Element(from: decoder) }
    }
}

/// A JSON value for the objects the contract does not detail. Read field by field; nothing is assumed.
public enum JSONValue: Decodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public subscript(key: String) -> JSONValue? {
        guard case .object(let fields) = self else { return nil }
        return fields[key]
    }

    public var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    /// The string, or nil when it is absent or empty.
    public var nonEmptyString: String? { stringValue.flatMap { $0.isEmpty ? nil : $0 } }

    public var numberValue: Double? {
        guard case .number(let value) = self, value.isFinite else { return nil }
        return value
    }

    public var intValue: Int? { numberValue.flatMap { Int(exactly: $0.rounded()) } }

    public var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    public var arrayValue: [JSONValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    public var isObject: Bool {
        guard case .object = self else { return false }
        return true
    }
}

/// A time as the relay sends it: epoch seconds on decision records, ISO 8601 text elsewhere.
/// `date` is nil when the time is not set (zero or empty) or cannot be read.
public struct RelayTime: Decodable, Equatable, Sendable {
    public let date: Date?

    public init(_ date: Date?) {
        self.date = date
    }

    /// Seconds, unless the size shows milliseconds. Zero means "not set".
    public init(epoch value: Double) {
        guard value.isFinite, value > 0 else { date = nil; return }
        date = Date(timeIntervalSince1970: value >= 1_000_000_000_000 ? value / 1000 : value)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            self.init(epoch: number)
        } else {
            self.init(ChatTimestamp.parse(try container.decode(String.self)))
        }
    }

    init(json: JSONValue?) {
        switch json {
        case .number(let value): self.init(epoch: value)
        case .string(let text): self.init(ChatTimestamp.parse(text))
        default: self.init(nil)
        }
    }
}

extension KeyedDecodingContainer {
    /// An optional field that never fails the object it belongs to.
    func readable<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// A required string that must not be empty (an id).
    func decodeID(_ key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard !value.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "\(key.stringValue) is empty")
        }
        return value
    }
}
