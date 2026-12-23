import Foundation

public enum FeatureFlagSource: String, WireEnum, CaseIterable {
    case kill, system, override, unknown
}

/// One workspace feature and why it is on or off.
public struct WorkspaceFeatureFlag: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let group: String
    public let scope: String
    public let description: String
    public let riskNote: String
    /// What applies now. The other fields only explain it.
    public let effective: Bool
    /// The workspace's own choice; nil follows the system.
    public let override: Bool?
    public let source: FeatureFlagSource
    public let killed: Bool
    public let systemEffective: Bool
    public let cappedBySystem: Bool
    public let parents: [String]
    public let blockedBy: [String]

    enum CodingKeys: String, CodingKey {
        case id, group, scope, description, effective, override, source, killed, parents
        case riskNote = "risk_note"
        case systemEffective = "system_effective"
        case cappedBySystem = "capped_by_system"
        case blockedBy = "blocked_by"
    }
}

public struct WorkspaceFeatureFlagList: Decodable, Equatable, Sendable {
    public let flags: ReadableList<WorkspaceFeatureFlag>
    /// Overrides are kept but have no effect at the moment.
    public let ignoreOverrides: Bool

    enum CodingKeys: String, CodingKey {
        case flags
        case ignoreOverrides = "ignore_overrides"
    }
}

/// Answer of changing one flag.
public struct WorkspaceFeatureFlagResult: Decodable, Equatable, Sendable {
    public let flag: WorkspaceFeatureFlag
    public let ignoreOverrides: Bool

    enum CodingKeys: String, CodingKey {
        case flag
        case ignoreOverrides = "ignore_overrides"
    }
}

/// Body of `PUT /feature-flags/{id}`: on, off, or an explicit null to follow the system again.
public struct WorkspaceFeatureFlagChange: Encodable, Equatable, Sendable {
    public let enabled: Bool?

    enum CodingKeys: String, CodingKey { case enabled }

    public init(enabled: Bool?) {
        self.enabled = enabled
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let enabled {
            try container.encode(enabled, forKey: .enabled)
        } else {
            try container.encodeNil(forKey: .enabled)
        }
    }
}
