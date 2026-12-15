import Foundation

/// One membership from `GET /api/client/v1/workspaces`. Field names are unconfirmed until the relay
/// publishes its schema (dewee#4257); only `id` is required.
public struct Workspace: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String?

    public init(id: String, name: String?) {
        self.id = id
        self.name = name
    }
}

public struct WorkspaceList: Decodable, Equatable, Sendable {
    public let workspaces: [Workspace]

    public init(workspaces: [Workspace]) {
        self.workspaces = workspaces
    }
}

/// A feature group's state from `GET /workspaces/{id}/capabilities`.
///
/// The app reads these and never invents its own gates. An unknown state fails closed: it is kept
/// as `.unknown` and is never usable.
public enum CapabilityState: Equatable, Sendable {
    case on
    case off
    case scopeRequired
    case forbidden
    case unsupported
    case unknown(String)

    init(rawValue: String) {
        switch rawValue {
        case "on": self = .on
        case "off": self = .off
        case "scope_required": self = .scopeRequired
        case "forbidden": self = .forbidden
        case "unsupported": self = .unsupported
        default: self = .unknown(rawValue)
        }
    }

    public var isUsable: Bool { self == .on }
}

public struct FeatureCapability: Decodable, Equatable, Sendable {
    public let state: CapabilityState
    public let reason: String?
    /// Parts of the group gated further (for chat: `attachments`, `run_status`). A child the server
    /// did not report is unavailable.
    public let children: [String: ChildCapability]

    public struct ChildCapability: Decodable, Equatable, Sendable {
        public let state: CapabilityState
        public let reason: String?

        enum CodingKeys: String, CodingKey { case state, reason }

        public init(state: CapabilityState, reason: String? = nil) {
            self.state = state
            self.reason = reason
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            state = CapabilityState(rawValue: try container.decode(String.self, forKey: .state))
            reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        }
    }

    enum CodingKeys: String, CodingKey { case state, reason, children }

    public init(state: CapabilityState, reason: String? = nil, children: [String: ChildCapability] = [:]) {
        self.state = state
        self.reason = reason
        self.children = children
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = CapabilityState(rawValue: try container.decode(String.self, forKey: .state))
        reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        children = (try? container.decodeIfPresent([String: ChildCapability].self, forKey: .children)) ?? [:]
    }

    /// A child's state; unreported means `.unsupported`, and nothing is usable while the group is not `on`.
    public func state(ofChild name: String) -> CapabilityState {
        guard state.isUsable else { return state }
        return children[name]?.state ?? .unsupported
    }
}

public struct WorkspaceCapabilities: Decodable, Equatable, Sendable {
    public let contractVersion: String
    public let features: [String: FeatureCapability]

    enum CodingKeys: String, CodingKey {
        case contractVersion = "contract_version"
        case features
    }

    public init(contractVersion: String, features: [String: FeatureCapability]) {
        self.contractVersion = contractVersion
        self.features = features
    }

    /// The group's state; a group the server did not report is `.unsupported`.
    public func state(of group: String) -> CapabilityState {
        features[group]?.state ?? .unsupported
    }
}
