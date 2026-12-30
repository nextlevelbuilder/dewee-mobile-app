import Foundation

/// One connector from `GET /workspaces/{id}/connectors/{connectorId}`.
public struct ConnectorEnvelope: Decodable, Equatable, Sendable {
    public let connector: Connector
}

/// Where to sign a connector in again: a page of the Dewee console.
public struct ConnectorReconnect: Decodable, Equatable, Sendable {
    public let handoffURL: String

    enum CodingKeys: String, CodingKey { case handoffURL = "handoff_url" }
}

/// A skill or package installed for the workspace.
public struct InstalledItem: Decodable, Equatable, Sendable {
    public let name: String
    public let version: String
    public let source: String
    public let status: String

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard let name = fields["name"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "item without a name"))
        }
        self.name = name
        version = fields["version"]?.stringValue ?? ""
        source = fields["source"]?.stringValue ?? ""
        status = fields["status"]?.stringValue ?? ""
    }
}

public struct InstalledList: Decodable, Equatable, Sendable {
    public let items: ReadableList<InstalledItem>
    /// The server could not read everything, or cut the list.
    public let isPartial: Bool

    enum CodingKeys: String, CodingKey {
        case items, truncated
        case unavailableSources = "unavailable_sources"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode(ReadableList<InstalledItem>.self, forKey: .items)
        let unavailable = container.readable(JSONValue.self, .unavailableSources)?.arrayValue ?? []
        isPartial = (container.readable(Bool.self, .truncated) ?? false) || !unavailable.isEmpty
    }
}

public enum SourceKind: String, WireEnum, CaseIterable {
    case calendar, table, unknown
}

public enum SourceScope: String, WireEnum, CaseIterable {
    case personal, workspace, unknown
}

public struct SourceColumn: Codable, Equatable, Sendable {
    public enum Kind: String, WireEnum, CaseIterable, Encodable {
        case string, number, boolean, unknown
    }

    public var name: String
    public var type: Kind

    public init(name: String, type: Kind) {
        self.name = name
        self.type = type
    }
}

/// A calendar or table this person may read.
public struct SourceBinding: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let title: String
    public let kind: SourceKind
    public let scope: SourceScope
    public let owned: Bool
    /// Who shared it, by name; nil for one's own and when unknown.
    public let ownerName: String?
    public let columns: [SourceColumn]

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard let id = fields["id"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "source without an id"))
        }
        self.id = id
        name = fields["name"]?.stringValue ?? ""
        title = fields["title"]?.stringValue ?? ""
        kind = SourceKind(wire: fields["kind"]?.stringValue)
        scope = SourceScope(wire: fields["scope"]?.stringValue)
        owned = fields["owned"]?.boolValue ?? false
        ownerName = fields["owner_name"]?.nonEmptyString
        columns = (fields["columns"]?.arrayValue ?? []).compactMap { column in
            column["name"]?.nonEmptyString.map { SourceColumn(name: $0, type: .init(wire: column["type"]?.stringValue)) }
        }
    }
}

public struct SourceBindingList: Decodable, Equatable, Sendable {
    public let bindings: ReadableList<SourceBinding>
    public let truncated: Bool

    enum CodingKeys: String, CodingKey { case bindings, truncated }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bindings = try container.decode(ReadableList<SourceBinding>.self, forKey: .bindings)
        truncated = container.readable(Bool.self, .truncated) ?? false
    }
}

public struct SourceEvent: Decodable, Equatable, Sendable {
    public let title: String
    /// Nil when the time cannot be read.
    public let start: Date?
    public let end: Date?
    /// The day as the server wrote it, which an all-day event keeps in every time zone.
    public let startText: String
    public let allDay: Bool
    public let location: String?
    public let attendeesCount: Int

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard fields.isObject, let start = fields["start"]?.nonEmptyString else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "event without a start"))
        }
        startText = start
        title = fields["title"]?.stringValue ?? ""
        self.start = RelayTime(json: fields["start"]).date
        end = RelayTime(json: fields["end"]).date
        allDay = fields["all_day"]?.boolValue ?? false
        location = fields["location"]?.nonEmptyString
        attendeesCount = max(0, fields["attendees_count"]?.intValue ?? 0)
    }
}

public struct SourceEvents: Decodable, Equatable, Sendable {
    public let events: ReadableList<SourceEvent>
    public let truncated: Bool
}

public struct SourceRows: Decodable, Equatable, Sendable {
    public let columns: [SourceColumn]
    public let rows: [[String: JSONValue]]
    public let totalRows: Int
    public let offset: Int

    enum CodingKeys: String, CodingKey {
        case columns, rows, offset
        case totalRows = "total_rows"
    }
}

public enum GoogleProduct: String, WireEnum, CaseIterable, Encodable {
    case calendar, sheets, unknown
}

public enum GoogleConnectionState: String, WireEnum, CaseIterable {
    case pendingAuthorization = "pending_authorization"
    case pendingConfirmation = "pending_confirmation"
    case connected
    case reconnectRequired = "reconnect_required"
    case unknown
}

public struct GoogleConnection: Decodable, Equatable, Sendable {
    public let scope: SourceScope
    public let status: GoogleConnectionState
    /// The person's own Google address, shown when they confirm it.
    public let email: String?
    public let products: [GoogleProduct]

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard fields.isObject else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a connection"))
        }
        scope = SourceScope(wire: fields["scope"]?.stringValue)
        status = GoogleConnectionState(wire: fields["status"]?.stringValue)
        email = fields["google_email"]?.nonEmptyString
        products = (fields["products"]?.arrayValue ?? []).map { GoogleProduct(wire: $0.stringValue) }
    }
}

public struct GoogleStatus: Decodable, Equatable, Sendable {
    public let connections: ReadableList<GoogleConnection>
    public let connectableProducts: [GoogleProduct]
    public let handoffAvailable: Bool
    public let pickerAvailable: Bool

    enum CodingKeys: String, CodingKey {
        case connections
        case connectableProducts = "connectable_products"
        case handoffAvailable = "handoff_available"
        case pickerAvailable = "picker_available"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        connections = try container.decode(ReadableList<GoogleConnection>.self, forKey: .connections)
        connectableProducts = (container.readable([GoogleProduct].self, .connectableProducts) ?? []).filter { $0 != .unknown }
        handoffAvailable = container.readable(Bool.self, .handoffAvailable) ?? false
        pickerAvailable = container.readable(Bool.self, .pickerAvailable) ?? false
    }

    /// The person's own connection, the only one this app changes.
    public var personal: GoogleConnection? { connections.items.first { $0.scope == .personal } }
}

public struct GoogleConnectStart: Decodable, Equatable, Sendable {
    public let authorizationURL: String

    enum CodingKeys: String, CodingKey { case authorizationURL = "authorization_url" }
}

public struct GoogleSheetPickStart: Decodable, Equatable, Sendable {
    public let pickID: String
    public let pickerURL: String

    enum CodingKeys: String, CodingKey {
        case pickID = "pick_id"
        case pickerURL = "picker_url"
    }
}

public enum GoogleSheetPickState: String, WireEnum, CaseIterable {
    case pending, completed, failed, expired, unknown
}

public struct GoogleSheetPickStatus: Decodable, Equatable, Sendable {
    public let status: GoogleSheetPickState
}

/// How the columns of a picked spreadsheet are read.
public enum SheetLayout: Equatable, Sendable {
    case stock, orders
    case columns([SourceColumn])
}
