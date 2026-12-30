import Foundation

public enum KnowledgeFilter: String, CaseIterable, Sendable {
    case shared, team, personal
}

/// A knowledge document. Only its id is certain; the contract does not detail the rest.
public struct KnowledgeDocument: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let path: String?
    public let docType: String?
    public let scope: String?
    public let summary: String?
    /// Present when one document is read.
    public let content: String?
    public let createdAt: Date?
    public let updatedAt: Date?

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard let id = fields["id"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "document without an id"))
        }
        self.id = id
        title = fields["title"]?.stringValue ?? ""
        path = fields["path"]?.nonEmptyString
        docType = fields["doc_type"]?.nonEmptyString
        scope = fields["scope"]?.nonEmptyString
        summary = fields["summary"]?.nonEmptyString
        content = fields["content"]?.stringValue
        createdAt = RelayTime(json: fields["created_at"]).date
        updatedAt = RelayTime(json: fields["updated_at"]).date
    }
}

public struct KnowledgeDocumentList: Decodable, Equatable, Sendable {
    public let documents: ReadableList<KnowledgeDocument>
    /// Opaque; sent back unchanged for the next page.
    public let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case documents
        case nextCursor = "next_cursor"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        documents = try container.decode(ReadableList<KnowledgeDocument>.self, forKey: .documents)
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor).flatMap { $0.isEmpty ? nil : $0 }
    }
}

public struct KnowledgeDocumentEnvelope: Decodable, Equatable, Sendable {
    public let document: KnowledgeDocument
}

public struct KnowledgeSearchResults: Decodable, Equatable, Sendable {
    public struct Hit: Decodable, Equatable, Sendable {
        public let document: KnowledgeDocument
        public let score: Double
    }

    public let results: ReadableList<Hit>
}

/// A person, product or topic the workspace's knowledge names.
public struct KnowledgeEntity: Decodable, Equatable, Sendable {
    public let fields: JSONValue
    public var id: String? { fields["id"]?.nonEmptyString }
    public var name: String? { fields["name"]?.nonEmptyString }
    public var type: String? { fields["type"]?.nonEmptyString ?? fields["entity_type"]?.nonEmptyString }
    public var description: String? { fields["description"]?.nonEmptyString }

    public init(from decoder: Decoder) throws {
        fields = try JSONValue(from: decoder)
        guard fields.isObject else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an object"))
        }
    }
}

public struct KnowledgeEntityList: Decodable, Equatable, Sendable {
    public let entities: ReadableList<KnowledgeEntity>
}

/// Who a new document is for.
public enum KnowledgeCreateScope: String, Encodable, CaseIterable, Sendable {
    /// Read by whoever may use the chosen agent's knowledge.
    case personal
    /// Read by every agent of the workspace; owners and admins only.
    case shared
}

/// A text document to add to Knowledge: the body of `POST …/knowledge/documents`.
public struct KnowledgeDocumentDraft: Encodable, Equatable, Sendable {
    /// The server's bounds, in Unicode code points.
    public static let maxTitleLength = 200
    public static let maxContentLength = 100_000

    public let agentID: String
    public let title: String
    public let content: String
    public let scope: KnowledgeCreateScope

    enum CodingKeys: String, CodingKey {
        case title, content, scope
        case agentID = "agent_id"
    }

    public init(agentID: String, title: String, content: String, scope: KnowledgeCreateScope) {
        self.agentID = agentID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.content = content
        self.scope = scope
    }

    public var isTitleTooLong: Bool { title.unicodeScalars.count > Self.maxTitleLength }
    public var isContentTooLong: Bool { content.unicodeScalars.count > Self.maxContentLength }

    /// Whether it can be sent: an agent, a title and some text, within the bounds and without control
    /// characters other than line breaks and tabs in the text.
    public var isSendable: Bool {
        !agentID.isEmpty && !title.isEmpty && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isTitleTooLong && !isContentTooLong
            && title.unicodeScalars.allSatisfy { !Self.isControl($0) }
            && content.unicodeScalars.allSatisfy { $0 == "\n" || $0 == "\r" || $0 == "\t" || !Self.isControl($0) }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value <= 0x1F || scalar.value == 0x7F
    }
}
