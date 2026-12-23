import Foundation

public enum SearchScope: String, WireEnum, CaseIterable {
    case knowledge, tasks, agents
    case teamTasks = "team_tasks"
    case unknown

    /// The order the relay expects.
    public static let searchable: [SearchScope] = [.knowledge, .tasks, .teamTasks, .agents]
}

public enum SearchSectionStatus: String, WireEnum, CaseIterable {
    case ok, partial, forbidden, off, timeout, error, unknown

    /// Results of any other status are not shown.
    public var hasResults: Bool { self == .ok || self == .partial }
}

/// A piece of a result's text; `isMatch` marks what matched the query.
public struct SearchSegment: Decodable, Equatable, Sendable {
    public let text: String
    public let isMatch: Bool

    enum CodingKeys: String, CodingKey {
        case text
        case isMatch = "match"
    }

    public init(text: String, isMatch: Bool) {
        self.text = Self.displayable(text)
        self.isMatch = isMatch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(text: try container.decode(String.self, forKey: .text), isMatch: container.readable(Bool.self, .isMatch) ?? false)
    }

    /// Controls become spaces; characters that hide or reorder text are dropped.
    private static func displayable(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: scalars.append(" ")
            default:
                if scalar == "/" || scalar == "\\" || !ChatFileSafety.isUnsafe(scalar) { scalars.append(scalar) }
            }
        }
        return String(scalars)
    }
}

public struct SearchResult: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let title: [SearchSegment]
    public let snippet: [SearchSegment]
    public let updatedAt: RelayTime?
    /// Ids that say what to open, such as `document_id`.
    public let open: [String: String]

    enum CodingKeys: String, CodingKey {
        case id, kind, title, snippet, open
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeID(.id)
        kind = try container.decode(String.self, forKey: .kind)
        title = try container.decode([SearchSegment].self, forKey: .title)
        snippet = container.readable([SearchSegment].self, .snippet) ?? []
        updatedAt = container.readable(RelayTime.self, .updatedAt)
        open = (container.readable([String: JSONValue].self, .open) ?? [:]).compactMapValues(\.stringValue)
    }

    public var titleText: String { title.map(\.text).joined() }
}

/// One scope's answer. A scope the person may not search says so, and carries nothing.
public struct SearchSection: Decodable, Equatable, Sendable {
    public let scope: SearchScope
    public let status: SearchSectionStatus
    public let total: Int
    /// There are at least `total` results.
    public let totalCapped: Bool
    /// Opaque; sent back unchanged with exactly this scope.
    public let nextCursor: String?
    public let results: [SearchResult]

    enum CodingKeys: String, CodingKey {
        case scope, status, total, results
        case totalCapped = "total_capped"
        case nextCursor = "next_cursor"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scope = try container.decode(SearchScope.self, forKey: .scope)
        status = try container.decode(SearchSectionStatus.self, forKey: .status)
        let list = try container.decode(ReadableList<SearchResult>.self, forKey: .results)
        let total = try container.decode(Double.self, forKey: .total)
        let capped = try container.decode(Bool.self, forKey: .totalCapped)
        let cursor = try container.decodeIfPresent(String.self, forKey: .nextCursor).flatMap { $0.isEmpty ? nil : $0 }
        results = status.hasResults ? list.items : []
        self.total = status.hasResults ? max(0, Int(exactly: total.rounded()) ?? 0) : 0
        totalCapped = status.hasResults && capped
        nextCursor = status.hasResults ? cursor : nil
    }
}

/// Answer of `POST /workspaces/{id}/search`: one section for each known scope.
public struct WorkspaceSearchResults: Decodable, Equatable, Sendable {
    public let sections: [SearchSection]

    enum CodingKeys: String, CodingKey { case sections }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var seen: Set<SearchScope> = [.unknown]
        sections = try container.decode(ReadableList<SearchSection>.self, forKey: .sections).items
            .filter { seen.insert($0.scope).inserted }
    }

    public func section(_ scope: SearchScope) -> SearchSection? { sections.first { $0.scope == scope } }
}

/// Body of `POST /workspaces/{id}/search`.
public struct WorkspaceSearchRequest: Encodable, Equatable, Sendable {
    public static let queryLength = 2...200

    public let query: String
    public let scopes: [SearchScope]
    public let limit: Int?
    public let cursor: String?

    enum CodingKeys: String, CodingKey {
        case scopes, limit, cursor
        case query = "q"
    }

    /// Nil when the relay would refuse it: a query of 2 to 200 characters once trimmed, at least
    /// one scope, at most 50 results, and a cursor only with a single scope.
    public init?(query: String, scopes: [SearchScope], limit: Int? = nil, cursor: String? = nil) {
        let text = query.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered = SearchScope.searchable.filter(scopes.contains)
        guard Self.queryLength.contains(text.unicodeScalars.count), !ordered.isEmpty,
              limit.map({ (1...50).contains($0) }) ?? true,
              cursor.map({ (1...512).contains($0.count) && ordered.count == 1 }) ?? true else { return nil }
        self.query = text
        self.scopes = ordered
        self.limit = limit
        self.cursor = cursor
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(query, forKey: .query)
        try container.encode(scopes.map(\.rawValue), forKey: .scopes)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(cursor, forKey: .cursor)
    }
}
