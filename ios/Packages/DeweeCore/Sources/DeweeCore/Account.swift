import Foundation

/// Answer of `GET /me`: who is signed in, and what the access token may do.
public struct AccountIdentity: Decodable, Equatable, Sendable {
    public struct User: Decodable, Equatable, Sendable {
        public let id: String
        public let email: String
        public let displayName: String?

        enum CodingKeys: String, CodingKey {
            case id, email
            case displayName = "display_name"
        }

        public init(id: String, email: String, displayName: String?) {
            self.id = id
            self.email = email
            self.displayName = displayName
        }
    }

    public struct Authorization: Decodable, Equatable, Sendable {
        public let mode: String
        public let clientID: String
        public let scopes: [String]
        public let expiresAt: RelayTime

        enum CodingKeys: String, CodingKey {
            case mode, scopes
            case clientID = "client_id"
            case expiresAt = "expires_at"
        }
    }

    public let user: User
    public let auth: Authorization
}

/// A request to delete the account. Every field is optional in the contract.
public struct AccountDeletionRequest: Decodable, Equatable, Sendable {
    public let id: String?
    public let status: String?
    public let requestedAt: RelayTime?
    public let scheduledFor: RelayTime?
    public let cancelledAt: RelayTime?
    public let source: String?

    enum CodingKeys: String, CodingKey {
        case id, status, source
        case requestedAt = "requested_at"
        case scheduledFor = "scheduled_for"
        case cancelledAt = "cancelled_at"
    }
}

/// Answer of `GET /account/deletion`: what deleting the account means before anyone confirms it.
public struct AccountDeletionOverview: Decodable, Equatable, Sendable {
    public let graceDays: Int?
    public let pending: AccountDeletionRequest?
    /// Something stands in the way of deletion. The contract does not detail its shape, so any
    /// value other than null, false or empty counts, and a screen must not offer to go on.
    public let blocked: JSONValue?
    /// Every id here must be sent back with the request.
    public let confirmWorkspaceIDs: [String]
    /// Ways to prove it is the person; `code` and `password` are the ones a request can carry.
    public let stepUpMethods: [String]
    public let workspaces: [AffectedWorkspace]

    /// A workspace the deletion touches. The contract does not detail it.
    public struct AffectedWorkspace: Decodable, Equatable, Sendable {
        public let fields: JSONValue
        public var id: String? { fields["id"]?.nonEmptyString }
        public var name: String? { fields["name"]?.nonEmptyString }

        public init(from decoder: Decoder) throws { fields = try JSONValue(from: decoder) }
    }

    enum CodingKeys: String, CodingKey {
        case pending, blocked, workspaces
        case graceDays = "grace_days"
        case confirmWorkspaceIDs = "confirm_workspace_ids"
        case stepUpMethods = "step_up_methods"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        graceDays = try container.decodeIfPresent(Double.self, forKey: .graceDays).flatMap { Int(exactly: $0.rounded()) }
        pending = try container.decodeIfPresent(AccountDeletionRequest.self, forKey: .pending)
        blocked = try container.decodeIfPresent(JSONValue.self, forKey: .blocked)
        // A list that cannot be read must fail: a missed id would be a confirmation nobody gave.
        confirmWorkspaceIDs = try container.decodeIfPresent([String].self, forKey: .confirmWorkspaceIDs) ?? []
        stepUpMethods = try container.decodeIfPresent([String].self, forKey: .stepUpMethods) ?? []
        workspaces = try container.decodeIfPresent([AffectedWorkspace].self, forKey: .workspaces) ?? []
    }

    public var isBlocked: Bool {
        switch blocked {
        case nil, .null, .bool(false): return false
        case .array(let items): return !items.isEmpty
        case .object(let fields): return !fields.isEmpty
        case .string(let text): return !text.isEmpty
        default: return true
        }
    }
}

/// Answer of `POST /account/deletion/code`.
public struct AccountDeletionCodeSent: Decodable, Equatable, Sendable {
    public let sent: Bool
    public let expiresAt: RelayTime?

    enum CodingKeys: String, CodingKey {
        case sent
        case expiresAt = "expires_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sent = try container.decodeIfPresent(Bool.self, forKey: .sent) ?? false
        expiresAt = try container.decodeIfPresent(RelayTime.self, forKey: .expiresAt)
    }
}

/// Answer of `POST /account/deletion`.
public struct AccountDeletionSubmitted: Decodable, Equatable, Sendable {
    public let request: AccountDeletionRequest?
    /// Every device was signed out, this one included.
    public let signedOutEverywhere: Bool

    enum CodingKeys: String, CodingKey {
        case request
        case signedOutEverywhere = "signed_out_everywhere"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        request = try container.decodeIfPresent(AccountDeletionRequest.self, forKey: .request)
        signedOutEverywhere = try container.decodeIfPresent(Bool.self, forKey: .signedOutEverywhere) ?? false
    }
}

/// Answer of `POST /account/deletion/cancel`.
public struct AccountDeletionCancelled: Decodable, Equatable, Sendable {
    public let request: AccountDeletionRequest?
}

/// Body of `POST /account/deletion`: exactly one proof of identity, and the workspaces confirmed.
public struct AccountDeletionConfirmation: Encodable, Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable {
    public enum Proof: Equatable, Sendable {
        case emailedCode(String)
        case password(String)
    }

    public let proof: Proof
    public let confirmWorkspaceIDs: [String]

    public init(proof: Proof, confirmWorkspaceIDs: [String]) {
        self.proof = proof
        self.confirmWorkspaceIDs = confirmWorkspaceIDs
    }

    enum CodingKeys: String, CodingKey {
        case code, password
        case confirmWorkspaceIDs = "confirm_workspace_ids"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch proof {
        case .emailedCode(let code): try container.encode(code, forKey: .code)
        case .password(let password): try container.encode(password, forKey: .password)
        }
        try container.encode(confirmWorkspaceIDs, forKey: .confirmWorkspaceIDs)
    }

    /// Never prints the proof.
    public var description: String { "AccountDeletionConfirmation(workspaces: \(confirmWorkspaceIDs.count))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["workspaces": confirmWorkspaceIDs.count]) }
}
