import DeweeCore
import Foundation

/// Who asked for an action.
public enum RequesterKind: Equatable, Sendable {
    case agent(id: String)
    case person(userID: String)
    case unknown
}

/// Why no decision can be made.
public enum ClosedReason: Equatable, Sendable {
    case decided
    case expired
    /// The server says it takes no decision, or sent a status this app does not know.
    case notActionable
}

/// What a person can do with an approval at one moment.
public enum ApprovalActionability: Equatable, Sendable {
    case approveOrDeny
    /// Approving is refused: the server's reason, or nil when this app must refuse because the
    /// command that would run was not shown.
    case denyOnly(blockedReason: String?)
    case closed(ClosedReason)

    public var mayApprove: Bool { self == .approveOrDeny }

    public var mayDeny: Bool {
        if case .closed = self { return false }
        return true
    }
}

extension Approval {
    /// Workflow approvals run no command, so they have none to show and may have no hash.
    public var isWorkflowApproval: Bool {
        approvalType == "workflow_node" || approvalType == "workflow_publish"
    }

    /// `now` is asked at the tap too, not only when the list loaded.
    public func actionability(at now: Date) -> ApprovalActionability {
        switch status {
        case .pending: break
        case .approved, .denied: return .closed(.decided)
        case .expired: return .closed(.expired)
        case .unknown: return .closed(.notActionable)
        }
        if expired { return .closed(.expired) }
        if let deadline = expiresAt.date, deadline <= now { return .closed(.expired) }
        guard actionable, !commandHash.isEmpty || isWorkflowApproval else { return .closed(.notActionable) }
        guard approveAllowed else { return .denyOnly(blockedReason: approveBlockedReason) }
        guard isWorkflowApproval || !command.isEmpty else { return .denyOnly(blockedReason: nil) }
        return .approveOrDeny
    }

    /// The hash to send with a decision; nil only for a workflow approval that has none.
    public var decisionHash: String? { commandHash.isEmpty ? nil : commandHash }

    /// An agent that asked on a person's behalf is still the one that asked.
    public var requester: RequesterKind {
        let agent = agentID.isEmpty ? evidence["requested_by_agent_id"] ?? "" : agentID
        if !agent.isEmpty { return .agent(id: agent) }
        return requesterUserID.isEmpty ? .unknown : .person(userID: requesterUserID)
    }
}

extension InteractionCase {
    /// Mirrors a command approval, which the approvals list already shows and decides.
    public var mirrorsApproval: Bool { actionKind == "exec.command" }

    /// A question with set options. A typed answer is always refused; the options come with the case in
    /// full, and without them it is answered where it was asked.
    public var needsChoiceElsewhere: Bool { actionKind == "ui_action.choice" }

    /// More than this cannot be reviewed on a phone, so it is not approved from one.
    static let maxReviewableFacts = 16
    static let maxReviewableFactLength = 65_536

    /// Whether the person saw everything they would approve.
    public var isFullyShown: Bool {
        actionFacts.count <= Self.maxReviewableFacts
            && actionFacts.allSatisfy { !$0.withheld && $0.value.utf16.count <= Self.maxReviewableFactLength }
    }

    /// The decisions a screen may offer now, in the order to show them. Empty when there are none.
    public func decisions(at now: Date) -> [InteractionDecision] {
        needsChoiceElsewhere ? [] : openDecisions(at: now)
    }

    fileprivate func openDecisions(at now: Date) -> [InteractionDecision] {
        guard canDecide, state == .pending, !actionHash.isEmpty else { return [] }
        if let deadline = deadline.date, deadline <= now { return [] }
        let askMore: [InteractionDecision] = canAskMore ? [.askMore] : []
        switch kind {
        case .approval: return (isFullyShown ? [.approve, .deny] : [.deny]) + askMore
        case .consultation: return [.respond] + askMore
        case .takeover, .unknown: return []
        }
    }

    public var requester: RequesterKind { agentID.isEmpty ? .unknown : .agent(id: agentID) }
}

extension InteractionCaseDetail {
    /// The options to answer with here.
    public var answerableChoice: InteractionChoice? { summary.needsChoiceElsewhere ? choice : nil }

    /// The question has set options and they did not come with it.
    public var needsChoiceElsewhere: Bool { summary.needsChoiceElsewhere && choice == nil }

    /// Like the summary's, with a choice answered when its options are here.
    public func decisions(at now: Date) -> [InteractionDecision] {
        guard answerableChoice != nil else { return summary.decisions(at: now) }
        let open = summary.openDecisions(at: now)
        guard !open.isEmpty else { return [] }
        return [.respond] + (summary.canAskMore ? [.askMore] : [])
    }
}

extension WorkTask {
    /// Whether to offer stopping it. Only a task known to be live can be stopped; a finished one can
    /// still show as waiting for a person.
    public func mayStop(role: WorkspaceRole) -> Bool {
        role.mayManageWorkspace && status == .running && (state == .running || state == .needsHuman)
    }
}

extension TeamTask {
    public func mayReview(role: WorkspaceRole) -> Bool {
        role.mayManageWorkspace && status == .inReview
    }
}
