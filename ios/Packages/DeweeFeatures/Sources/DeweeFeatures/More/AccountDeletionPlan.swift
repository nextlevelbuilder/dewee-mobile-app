import DeweeCore
import Foundation

/// What deleting the account does, read from the server's overview so a screen can say it before
/// anyone confirms. Anything in it this app cannot read stands in the way: a consequence nobody
/// could see must not be agreed to.
public struct AccountDeletionPlan: Equatable, Sendable {
    public enum Effect: Equatable, Sendable {
        /// The person leaves; the workspace goes on without them.
        case leave
        /// The workspace closes for everyone. Each one is confirmed by itself.
        case close
        /// Someone else must own it first.
        case transferOwnershipFirst
        case cancelSubscriptionFirst
        case unknown

        public var isBlocker: Bool {
            switch self {
            case .leave, .close: return false
            case .transferOwnershipFirst, .cancelSubscriptionFirst, .unknown: return true
            }
        }
    }

    public struct AffectedWorkspace: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String?
        /// People in it, the person included, when the server says.
        public let memberCount: Int?
        public let effect: Effect
        public let needsConfirmation: Bool
    }

    public enum ProofMethod: String, Hashable, Sendable {
        case emailedCode, password
    }

    /// Days during which the request can be taken back.
    public let graceDays: Int?
    public let workspaces: [AffectedWorkspace]
    public let proofMethods: [ProofMethod]
    /// A request already waiting, or already being carried out.
    public let pending: AccountDeletionRequest?
    /// Something the server or this app holds against going on, beyond the workspaces listed.
    public let isBlockedOtherwise: Bool

    let confirmIDs: [String]

    public init(_ overview: AccountDeletionOverview) {
        let confirm = Set(overview.confirmWorkspaceIDs)
        var unreadable = false
        workspaces = overview.workspaces.compactMap { item in
            guard let id = item.id else {
                unreadable = true
                return nil
            }
            let name = item.name?.plainLine
            return AffectedWorkspace(
                id: id, name: name?.isEmpty == false ? name : nil, memberCount: item.fields["member_count"]?.intValue,
                effect: Self.effect(item.fields["outcome"]?.stringValue), needsConfirmation: confirm.contains(id))
        }
        graceDays = overview.graceDays.flatMap { $0 > 0 ? $0 : nil }
        pending = overview.pending
        confirmIDs = overview.confirmWorkspaceIDs
        proofMethods = overview.stepUpMethods.reduce(into: []) { methods, name in
            guard let method = Self.method(name), !methods.contains(method) else { return }
            methods.append(method)
        }
        let listed = Set(workspaces.map(\.id))
        let explained = workspaces.contains { $0.effect.isBlocker }
        // A workspace to confirm that is not in the list could only be confirmed blindly.
        isBlockedOtherwise = unreadable || !confirm.isSubset(of: listed) || (overview.isBlocked && !explained)
    }

    private static func effect(_ outcome: String?) -> Effect {
        switch outcome {
        case "leave": return .leave
        case "close": return .close
        case "blocked_transfer_ownership": return .transferOwnershipFirst
        case "blocked_active_subscription": return .cancelSubscriptionFirst
        default: return .unknown
        }
    }

    private static func method(_ name: String) -> ProofMethod? {
        switch name {
        case "email_code", "code": return .emailedCode
        case "password": return .password
        default: return nil
        }
    }

    public var isBlocked: Bool { isBlockedOtherwise || workspaces.contains { $0.effect.isBlocker } }

    public var toConfirm: [AffectedWorkspace] { workspaces.filter(\.needsConfirmation) }

    /// Whether the waiting request can still be taken back. One being carried out cannot.
    public var mayCancel: Bool { pending?.status == "pending" }
}
