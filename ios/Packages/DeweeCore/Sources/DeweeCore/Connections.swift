import Foundation

private func object(_ decoder: Decoder) throws -> (id: String, fields: JSONValue) {
    let fields = try JSONValue(from: decoder)
    guard let id = fields["id"]?.nonEmptyString else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "object without an id"))
    }
    return (id, fields)
}

/// A connector of the workspace from `GET /workspaces/{id}/connectors`.
public struct Connector: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let name: String
    public let transport: String
    public let enabled: Bool
    public let status: String
    public let needsReconnect: Bool
    public let lastErrorCode: String?

    public init(from decoder: Decoder) throws {
        let (id, fields) = try object(decoder)
        self.id = id
        kind = fields["kind"]?.stringValue ?? ""
        name = fields["name"]?.stringValue ?? ""
        transport = fields["transport"]?.stringValue ?? ""
        enabled = fields["enabled"]?.boolValue ?? false
        status = fields["status"]?.stringValue ?? ""
        needsReconnect = fields["needs_reconnect"]?.boolValue ?? false
        lastErrorCode = fields["last_error_code"]?.nonEmptyString
    }
}

public struct ConnectorList: Decodable, Equatable, Sendable {
    public let connectors: ReadableList<Connector>
    public let truncated: Bool

    enum CodingKeys: String, CodingKey { case connectors, truncated }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        connectors = try container.decode(ReadableList<Connector>.self, forKey: .connectors)
        truncated = container.readable(Bool.self, .truncated) ?? false
    }
}

public enum DeviceState: String, WireEnum, CaseIterable {
    case online, offline, revoked, unknown
}

/// A browser or computer paired with the workspace.
public struct PairedDevice: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let name: String
    public let platform: String?
    public let brokerVersion: String?
    public let lastSeenAt: Date?
    public let state: DeviceState

    public init(from decoder: Decoder) throws {
        let (id, fields) = try object(decoder)
        self.id = id
        kind = fields["kind"]?.stringValue ?? ""
        name = fields["name"]?.stringValue ?? ""
        platform = fields["platform"]?.nonEmptyString
        brokerVersion = fields["broker_version"]?.nonEmptyString
        lastSeenAt = RelayTime(json: fields["last_seen_at"]).date
        state = DeviceState(wire: fields["state"]?.stringValue)
    }
}

public struct PairedDeviceList: Decodable, Equatable, Sendable {
    public let devices: ReadableList<PairedDevice>
}

public struct PairedDeviceEnvelope: Decodable, Equatable, Sendable {
    public let device: PairedDevice
}

/// A permission to use a paired device. The contract does not detail it beyond what is read here.
public struct DeviceGrant: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let state: DeviceGrantState
    public let fields: JSONValue

    public init(from decoder: Decoder) throws {
        (id, fields) = try object(decoder)
        state = DeviceGrantState(wire: fields["state"]?.stringValue ?? fields["status"]?.stringValue)
    }
}

public enum DeviceGrantState: String, WireEnum, CaseIterable {
    case active, expired, revoked, unknown
}

public struct DeviceGrantList: Decodable, Equatable, Sendable {
    public let grants: ReadableList<DeviceGrant>
}

public struct DeviceGrantEnvelope: Decodable, Equatable, Sendable {
    public let grant: DeviceGrant
}
