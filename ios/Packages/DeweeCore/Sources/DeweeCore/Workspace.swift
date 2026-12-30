import Foundation

/// What a member may do in a workspace. Used only to choose what to show: the relay checks again.
public enum WorkspaceRole: String, WireEnum, CaseIterable {
    case owner, admin, operatorRole = "operator", member, viewer
    case unknown
}

/// Whether a workspace can be worked in. Only `active` can.
public enum WorkspaceStatus: String, WireEnum, CaseIterable {
    case active, suspended
    case notReady = "not_ready"
    case unknown

    public var isUsable: Bool { self == .active }
}

/// One membership from `GET /workspaces`. A role or status that is missing or not known to this
/// app reads as `unknown`, which grants nothing.
public struct Workspace: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let role: WorkspaceRole
    public let status: WorkspaceStatus

    enum CodingKeys: String, CodingKey { case id, name, role, status }

    public init(id: String, name: String?, role: WorkspaceRole = .unknown, status: WorkspaceStatus = .unknown) {
        self.id = id
        self.name = name
        self.role = role
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        role = container.readable(WorkspaceRole.self, .role) ?? .unknown
        status = container.readable(WorkspaceStatus.self, .status) ?? .unknown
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

    /// The reasons a server gives are a closed set, so an `on` that carries any other reason is not
    /// trusted.
    init(rawValue: String, reason: String?) {
        let known: Set<String> = ["unsupported", "client_unavailable", "scope_required", "forbidden"]
        let state = CapabilityState(rawValue: rawValue)
        if state == .on, let reason, !known.contains(reason) {
            self = .unknown(rawValue)
        } else {
            self = state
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
            reason = try? container.decodeIfPresent(String.self, forKey: .reason)
            state = CapabilityState(rawValue: try container.decode(String.self, forKey: .state), reason: reason)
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
        reason = try? container.decodeIfPresent(String.self, forKey: .reason)
        state = CapabilityState(rawValue: try container.decode(String.self, forKey: .state), reason: reason)
        // A child that cannot be read is left out, so it is unavailable without hiding its siblings.
        children = (container.readable([String: JSONValue].self, .children) ?? [:]).compactMapValues { child in
            let reason = child["reason"]?.stringValue
            return child["state"]?.stringValue.map {
                ChildCapability(state: CapabilityState(rawValue: $0, reason: reason), reason: reason)
            }
        }
    }

    /// A child's state; unreported means `.unsupported`, and nothing is usable while the group is not `on`.
    public func state(ofChild name: String) -> CapabilityState {
        guard state.isUsable else { return state }
        return children[name]?.state ?? .unsupported
    }
}

/// Names of the feature groups this app reads.
public enum CapabilityGroup: String, CaseIterable, Sendable {
    case chat, work, usage, knowledge, activity, connectors, devices, search, agents, sources
    /// Setup cards.
    case actions
    /// Reading DevBoxes, and apart from that waking, sleeping and stopping them.
    case devbox
    case devboxControl = "devbox_control"
    /// Group and direct messages. Its `agent_adapter` child says whether agents can take part.
    case collab
}

/// Answer of `GET /workspaces/{id}/capabilities`. Advisory: every route checks again.
public struct WorkspaceCapabilities: Decodable, Equatable, Sendable {
    public let contractVersion: String
    public let features: [String: FeatureCapability]
    /// Running tools on a paired computer. Unreported is `.unsupported`.
    public let computerUse: FeatureCapability.ChildCapability
    /// Changing the workspace's feature flags. Unreported is `.unsupported`.
    public let featureFlags: FeatureCapability.ChildCapability
    /// Who the Super Agent sends data to; nil when the server does not say.
    public let aiProcessor: AIProcessor?

    enum CodingKeys: String, CodingKey {
        case contractVersion = "contract_version"
        case features
        case computerUse = "computer_use"
        case featureFlags = "feature_flags"
        case aiProcessor = "ai_processor"
    }

    public init(
        contractVersion: String, features: [String: FeatureCapability],
        computerUse: FeatureCapability.ChildCapability = .init(state: .unsupported),
        featureFlags: FeatureCapability.ChildCapability = .init(state: .unsupported),
        aiProcessor: AIProcessor? = nil
    ) {
        self.contractVersion = contractVersion
        self.features = features
        self.computerUse = computerUse
        self.featureFlags = featureFlags
        self.aiProcessor = aiProcessor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contractVersion = try container.decode(String.self, forKey: .contractVersion)
        // A group this app cannot read is left out, which makes it unsupported and hides nothing else.
        features = try container.decode([String: ReadableFeature].self, forKey: .features).compactMapValues(\.value)
        let unsupported = FeatureCapability.ChildCapability(state: .unsupported)
        computerUse = container.readable(FeatureCapability.ChildCapability.self, .computerUse) ?? unsupported
        featureFlags = container.readable(FeatureCapability.ChildCapability.self, .featureFlags) ?? unsupported
        aiProcessor = container.readable(AIProcessor.self, .aiProcessor)
    }

    private struct ReadableFeature: Decodable {
        let value: FeatureCapability?
        init(from decoder: Decoder) throws { value = try? FeatureCapability(from: decoder) }
    }

    /// The group's state; a group the server did not report is `.unsupported`.
    public func state(of group: String) -> CapabilityState {
        features[group]?.state ?? .unsupported
    }

    public func state(of group: CapabilityGroup) -> CapabilityState { state(of: group.rawValue) }

    /// Adding a document to Knowledge. It is open to every member who may chat, also to one who may not
    /// browse the documents, so the server reports it beside a `knowledge` group that is not `on`.
    public var documentCreate: CapabilityState {
        guard let knowledge = features[CapabilityGroup.knowledge.rawValue],
              [.on, .forbidden, .scopeRequired].contains(knowledge.state) else { return .unsupported }
        return knowledge.children["document_create"]?.state ?? .unsupported
    }

    /// A part of a group; unreported is `.unsupported`, and nothing is usable while the group is not.
    public func state(of group: CapabilityGroup, child: String) -> CapabilityState {
        features[group.rawValue]?.state(ofChild: child) ?? .unsupported
    }
}
