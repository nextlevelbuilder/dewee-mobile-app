import DeweeCore
import DeweeNetworking
import Foundation

/// What became of a decision. It is never shown as done before the server confirms it, and an
/// `unknown` one is never sent again as new: read the live state, or repeat it with the same
/// idempotency key.
public enum DecisionOutcome: Equatable, Sendable {
    /// The server confirmed this decision.
    case resolved
    /// Someone or something else settled it first.
    case resolvedElsewhere
    case expired
    /// What was reviewed is not what is waiting now. Review it again.
    case changed
    /// The run it belonged to ended, so nothing waits for an answer.
    case withdrawn
    /// An earlier run of the same command started and never reported a result. Approving again
    /// needs the person to confirm that.
    case earlierRunUnknown([PriorApproval])
    /// It does not exist any more, or is not visible to this account.
    case gone
    /// The server did not take the decision; nothing was done. `reason` is its code, when it gave one.
    case refused(RelayErrorKind, reason: String?)
    /// Nobody can say yet whether it was done.
    case unknown
}

/// The outcome with the request id a person can copy when it went wrong.
public struct DecisionResult: Equatable, Sendable {
    public let outcome: DecisionOutcome
    public let requestID: String?

    public init(outcome: DecisionOutcome, requestID: String? = nil) {
        self.outcome = outcome
        self.requestID = requestID
    }

    /// Reads a failed decision. Anything that leaves room for the write having happened is `unknown`.
    public init(failure: Error) {
        guard let failure = failure as? RelayFailure else {
            self.init(outcome: .unknown)
            return
        }
        let facts = failure as? RefusalFacts
        self.init(
            outcome: Self.outcome(failure.relayError, reason: facts?.reason, priors: facts?.priorApprovals ?? []),
            requestID: failure.relayError.requestID
        )
    }

    private static func outcome(_ error: RelayError, reason: String?, priors: [PriorApproval]) -> DecisionOutcome {
        guard error.writeCertainlyRefused, reason != "idempotency_key_reused" else { return .unknown }
        if case .server(_, "approval_expired", _, _, _) = error { return .expired }
        switch reason {
        case "expired", "case_expired": return .expired
        case "already_decided", "already_resolved", "invalid_transition": return .resolvedElsewhere
        case "command_changed", "action_mismatch", "state_changed": return .changed
        case "approval_run_not_waiting": return .withdrawn
        case "approval_prior_outcome_unknown": return .earlierRunUnknown(priors)
        default: break
        }
        return error.kind == .notFound ? .gone : .refused(error.kind, reason: reason)
    }
}

/// What every typed refusal carries, whatever its live subject is.
private protocol RefusalFacts {
    var reason: String? { get }
    var priorApprovals: [PriorApproval] { get }
}

extension RelayRefusal: RefusalFacts {}

/// A decision on an approval.
public enum ApprovalDecision: Equatable, Sendable, CaseIterable {
    case approve, deny
}

extension DecisionOutcome {
    /// Reads the approval the server returned. Only the status that was asked for confirms it.
    public init(_ decision: ApprovalDecision, answer: Approval) {
        switch (decision, answer.status) {
        case (.approve, .approved), (.deny, .denied): self = .resolved
        case (.approve, .denied), (.deny, .approved): self = .resolvedElsewhere
        case (_, .expired): self = .expired
        case (_, .pending), (_, .unknown): self = .unknown
        }
    }

    /// Reads the case the server returned. Asking for more leaves the case open, so there the
    /// accepted request is the confirmation.
    public init(_ decision: InteractionDecision, answer: InteractionCase) {
        switch (decision, answer.state) {
        case (.askMore, .pending): self = .resolved
        case (.approve, .approved), (.approve, .executing), (.approve, .completed), (.approve, .failed): self = .resolved
        case (.deny, .denied), (.respond, .responded): self = .resolved
        case (_, .expired): self = .expired
        case (_, .cancelled), (_, .revoked): self = .withdrawn
        case (_, .pending), (_, .unknown): self = .unknown
        case (_, .approved), (_, .denied), (_, .responded), (_, .executing), (_, .completed), (_, .failed):
            self = .resolvedElsewhere
        }
    }

    /// Reads the task that stopping returned. One that finished on its own was not stopped.
    public init(stopped task: WorkTask) {
        switch task.state {
        case .stopped: self = .resolved
        case .completed, .failed: self = .resolvedElsewhere
        case .running, .needsHuman, .outcomeUnknown, .unknown: self = .unknown
        }
    }

    /// Reads the team task a review returned: approving completes it, rejecting cancels it.
    public init(_ decision: ApprovalDecision, reviewed task: TeamTask) {
        switch (decision, task.status) {
        case (.approve, .completed), (.deny, .cancelled): self = .resolved
        case (.approve, .cancelled), (.deny, .completed): self = .resolvedElsewhere
        default: self = .unknown
        }
    }

    /// Reads the device that revoking returned; it must be the same one.
    public init(revoked device: PairedDevice, id: String) {
        self = device.id == id && device.state == .revoked ? .resolved : .unknown
    }

    public init(revoked grant: DeviceGrant, id: String) {
        self = grant.id == id && grant.state == .revoked ? .resolved : .unknown
    }
}
