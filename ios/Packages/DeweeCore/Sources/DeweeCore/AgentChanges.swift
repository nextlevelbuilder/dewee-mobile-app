import Foundation

/// A new agent, as much as the person has to say about it. The server gives it the workspace's model.
public struct AgentDraft: Equatable, Sendable {
    public var name: String
    public var about: String
    /// Monthly spending limit; nil leaves the server's default.
    public var monthlyBudgetCents: Int?

    public init(name: String, about: String = "", monthlyBudgetCents: Int? = nil) {
        self.name = name
        self.about = about
        self.monthlyBudgetCents = monthlyBudgetCents
    }
}

/// A change of what an agent may use: its profile and what is blocked whatever the profile says.
public struct ToolPolicyEdit: Equatable, Sendable {
    /// Nil keeps the profile.
    public var profile: String?
    public var denyAdd: [String]
    public var denyRemove: [String]

    public init(profile: String? = nil, denyAdd: [String] = [], denyRemove: [String] = []) {
        self.profile = profile
        self.denyAdd = denyAdd
        self.denyRemove = denyRemove
    }

    public var isEmpty: Bool { profile == nil && denyAdd.isEmpty && denyRemove.isEmpty }
}

/// Who is asked before an agent acts, when it needs a person.
public enum OversightReviewers: String, CaseIterable, Sendable {
    case ownersAndAdmins = "admin"
    case owners = "owner"
}

public enum OversightChange: Equatable, Sendable {
    /// Replaces the agent's whole oversight settings.
    case set(reviewers: OversightReviewers, askAboutEverything: Bool, locale: String)
    case clear
}

/// An agent's tool profile and lists, as a preview reports them.
public struct ToolPolicy: Equatable, Sendable {
    public let profile: String
    public let allow: [String]
    public let deny: [String]
    public let alsoAllow: [String]

    public init(profile: String, allow: [String] = [], deny: [String] = [], alsoAllow: [String] = []) {
        self.profile = profile
        self.allow = allow
        self.deny = deny
        self.alsoAllow = alsoAllow
    }

    init?(json: JSONValue?) {
        guard let json, json.isObject else { return nil }
        func list(_ key: String) -> [String] { (json[key]?.arrayValue ?? []).compactMap(\.nonEmptyString) }
        self.init(
            profile: json["profile"]?.stringValue ?? "", allow: list("allow"), deny: list("deny"),
            alsoAllow: list("also_allow"))
    }
}

/// The answer of a tool policy preview. It changed nothing.
public struct ToolPolicyPreview: Decodable, Equatable, Sendable {
    /// Sent back with the real change, so a policy changed meanwhile is refused.
    public let version: String
    public let changed: Bool
    public let current: ToolPolicy
    public let result: ToolPolicy

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        guard fields["validateOnly"]?.boolValue == true, let version = fields["version"]?.nonEmptyString,
              let changed = fields["changed"]?.boolValue, let current = ToolPolicy(json: fields["current"]),
              let result = ToolPolicy(json: fields["result"]) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a preview"))
        }
        self.version = version
        self.changed = changed
        self.current = current
        self.result = result
    }
}

/// A change that waits for a person's approval. After it is approved the same request is sent again
/// with `approvalID`.
public struct AgentChangeApproval: Equatable, Sendable {
    public let approvalID: String
    public let deadline: Date?
    /// The requester is the only person who can approve, and does so explicitly.
    public let selfDecided: Bool
    /// The request could not be shown whole, so it can only be denied.
    public let denyOnly: Bool
    /// The interaction case to read and decide, when the server named one.
    public let caseID: String?

    init?(json: JSONValue) {
        guard json["status"]?.stringValue == "pending", let id = json["approval_id"]?.nonEmptyString else { return nil }
        approvalID = id
        deadline = RelayTime(json: json["decision_deadline"]).date
        selfDecided = json["self_decided"]?.boolValue ?? false
        denyOnly = json["deny_only"]?.boolValue ?? false
        // Only the id is taken from the path: a path from a server is never followed as it is.
        caseID = json["interaction_path"]?.stringValue?.split(separator: "/").last.map(String.init)
            .flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
    }
}

/// The answer of creating an agent or changing its tools or oversight: done, or waiting.
public enum AgentChangeAnswer: Decodable, Equatable, Sendable {
    case done(oversightHash: String?)
    case waiting(AgentChangeApproval)

    public init(from decoder: Decoder) throws {
        let fields = try JSONValue(from: decoder)
        func unreadable() -> DecodingError {
            .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an answer to a change"))
        }
        if let approval = fields["approval"] {
            guard let approval = AgentChangeApproval(json: approval) else { throw unreadable() }
            self = .waiting(approval)
        } else if fields["ok"]?.boolValue == true {
            self = .done(oversightHash: nil)
        } else if fields["set"]?.boolValue != nil {
            self = .done(oversightHash: fields["hash"]?.nonEmptyString)
        } else {
            throw unreadable()
        }
    }
}
