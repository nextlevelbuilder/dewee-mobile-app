import DeweeCore
import DeweeNetworking
import Foundation

/// A person's answer to an approval.
public enum ApprovalAnswer: Equatable, Sendable {
    case approve
    case deny(reason: String)

    /// The longest reason the server takes.
    public static let maxReasonLength = 1000

    var decision: ApprovalDecision { self == .approve ? .approve : .deny }
}

/// A person's answer to something an agent asked.
public enum InteractionAnswer: Equatable, Sendable {
    case approve, deny, askMore
    case respond(String)

    /// The longest reply the server takes.
    public static let maxResponseLength = 4000

    public var decision: InteractionDecision {
        switch self {
        case .approve: return .approve
        case .deny: return .deny
        case .askMore: return .askMore
        case .respond: return .respond
        }
    }
}

public typealias ApprovalReview = DecisionReview<Approval, ApprovalAnswer>
public typealias InteractionReview = DecisionReview<InteractionCaseDetail, InteractionAnswer>

extension DecisionRules where Subject == Approval, Answer == ApprovalAnswer {
    static func approval(_ id: String) -> Self {
        Self(
            read: { context in
                try await context.relay.approval(
                    workspaceID: context.workspaceID, approvalID: id, scope: context.approvalScope,
                    tokens: context.tokens)
            },
            isSameRequest: { read, live in live.status != .pending || read.requestFacts == live.requestFacts },
            settled: { answer, live in
                switch live.status {
                case .pending: return live.expired ? .expired : nil
                case .unknown: return nil
                case .approved, .denied, .expired: return DecisionOutcome(answer.decision, answer: live)
                }
            },
            blocked: { context, answer, live, now in
                guard context.mayDecideForWorkspace else { return .refused(.denied, reason: nil) }
                switch live.actionability(at: now) {
                case .approveOrDeny: return nil
                case .denyOnly(let reason): return answer == .approve ? .refused(.denied, reason: reason) : nil
                case .closed(.expired): return .expired
                case .closed(.decided): return .resolvedElsewhere
                case .closed(.notActionable): return .withdrawn
                }
            },
            send: { context, answer, read, key in
                switch answer {
                case .approve:
                    // An earlier run without a known result is never confirmed from a phone.
                    return try await context.relay.approve(
                        workspaceID: context.workspaceID, approvalID: id, commandHash: read.decisionHash, reason: nil,
                        confirmUnknownOutcome: false, idempotencyKey: key, tokens: context.tokens)
                case .deny(let reason):
                    return try await context.relay.deny(
                        workspaceID: context.workspaceID, approvalID: id, commandHash: read.decisionHash, reason: reason,
                        idempotencyKey: key, tokens: context.tokens)
                }
            },
            confirmed: { DecisionOutcome($0.decision, answer: $1) },
            isHeldByEarlierRun: { $0 == .approve }
        )
    }
}

extension DecisionRules where Subject == InteractionCaseDetail, Answer == InteractionAnswer {
    static func interaction(_ id: String) -> Self {
        Self(
            read: { context in
                try await context.relay.interaction(
                    workspaceID: context.workspaceID, caseID: id, tokens: context.tokens)
            },
            isSameRequest: { read, live in
                let picks = read.choice == live.choice
                let (read, live) = (read.summary, live.summary)
                return live.state != .pending
                    || (read.actionHash == live.actionHash && read.actionSummary == live.actionSummary && picks
                        && read.actionFacts == live.actionFacts && read.kind == live.kind && read.risk == live.risk)
            },
            settled: { answer, live in
                switch live.summary.state {
                case .pending, .unknown: return nil
                default: return DecisionOutcome(answer.decision, answer: live.summary)
                }
            },
            blocked: { _, answer, live, now in
                if live.decisions(at: now).contains(answer.decision) {
                    // Only the options asked about are an answer.
                    if case .respond(let text) = answer, let choice = live.answerableChoice,
                       choice.response(for: Set(text.split(separator: ",").map(String.init))) != text {
                        return .refused(.invalid, reason: nil)
                    }
                    return nil
                }
                if let deadline = live.summary.deadline.date, deadline <= now { return .expired }
                return live.summary.state == .pending ? .refused(.denied, reason: nil) : .withdrawn
            },
            send: { context, answer, read, key in
                var response: String?
                if case .respond(let text) = answer { response = text }
                return try await context.relay.resolveInteraction(
                    workspaceID: context.workspaceID, caseID: id, decision: answer.decision,
                    expectedActionHash: read.summary.actionHash, response: response, idempotencyKey: key,
                    tokens: context.tokens)
            },
            confirmed: { DecisionOutcome($0.decision, answer: $1.summary) }
        )
    }
}

extension WorkspaceContext {
    /// Everyone sees their own requests; owners and admins also see the workspace's.
    var approvalScope: ApprovalScope { mayDecideForWorkspace ? .workspace : .mine }
}

/// How far an approved command got.
public enum ApprovalProgress: Equatable, Sendable {
    case waiting, approved, running, completed, failed, denied, expired
    /// It started, and nobody knows how it ended.
    case outcomeUnknown
    /// A status new to this app.
    case unknown
}

extension Approval {
    /// The status comes first: only an approved request can have run.
    public var progress: ApprovalProgress {
        switch status {
        case .pending: return expired ? .expired : .waiting
        case .denied: return .denied
        case .expired: return .expired
        case .unknown: return .unknown
        case .approved: break
        }
        switch displayState {
        case "running": return .running
        case "completed": return .completed
        case "failed": return .failed
        case "outcome_unknown": return .outcomeUnknown
        default: return .approved
        }
    }

    /// Everything on screen that a person bases a decision on.
    var requestFacts: [String] {
        [
            commandHash, command, commandSummary, approvalType, riskClass, workingDirectory, requestReason,
            expectedEffects, agentID, requesterUserID,
        ] + evidence.keys.sorted().flatMap { [$0, evidence[$0] ?? ""] }
    }
}
