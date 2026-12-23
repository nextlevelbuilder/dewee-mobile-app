import DeweeCore
import DeweeNetworking
import Foundation

/// The one thing a person can ask of their own task.
public enum TaskStop: Equatable, Sendable {
    case stop
}

/// A person's review of a team's task.
public enum TeamTaskAnswer: Equatable, Sendable {
    case approve
    case reject(reason: String)

    /// The longest reason the server takes.
    public static let maxReasonLength = 2000

    var decision: ApprovalDecision { self == .approve ? .approve : .deny }
}

public typealias TaskStopReview = DecisionReview<WorkTask, TaskStop>
public typealias TeamTaskReview = DecisionReview<TeamTask, TeamTaskAnswer>

extension DecisionRules where Subject == WorkTask, Answer == TaskStop {
    static func stopping(_ id: String) -> Self {
        Self(
            read: { context in
                try await context.relay.task(workspaceID: context.workspaceID, taskID: id, tokens: context.tokens)
            },
            // Progress moves on while a person looks at a task; it is still the same task.
            isSameRequest: { _, _ in true },
            settled: { _, live in
                let outcome = DecisionOutcome(stopped: live)
                return outcome == .unknown ? nil : outcome
            },
            blocked: { context, _, live, _ in
                context.mayStop(live) ? nil : .refused(.conflict, reason: nil)
            },
            send: { context, _, _, key in
                try await context.relay.stopTask(
                    workspaceID: context.workspaceID, taskID: id, idempotencyKey: key, tokens: context.tokens)
            },
            confirmed: { DecisionOutcome(stopped: $1) }
        )
    }
}

extension DecisionRules where Subject == TeamTask, Answer == TeamTaskAnswer {
    static func teamTask(_ id: String, team: String) -> Self {
        Self(
            read: { context in
                try await context.relay.teamTask(
                    workspaceID: context.workspaceID, teamID: team, taskID: id, tokens: context.tokens)
            },
            isSameRequest: { read, live in
                live.status != .inReview
                    || (read.subject == live.subject && read.description == live.description)
            },
            settled: { answer, live in
                switch live.status {
                case .inReview, .unknown: return nil
                case .completed, .cancelled: return DecisionOutcome(answer.decision, reviewed: live)
                case .pending, .blocked, .failed, .stale, .inProgress: return .withdrawn
                }
            },
            blocked: { context, _, live, _ in
                context.mayReview(live) ? nil : .refused(.denied, reason: nil)
            },
            send: { context, answer, _, key in
                switch answer {
                case .approve:
                    return try await context.relay.approveTeamTask(
                        workspaceID: context.workspaceID, teamID: team, taskID: id, idempotencyKey: key,
                        tokens: context.tokens)
                case .reject(let reason):
                    return try await context.relay.rejectTeamTask(
                        workspaceID: context.workspaceID, teamID: team, taskID: id, reason: reason,
                        idempotencyKey: key, tokens: context.tokens)
                }
            },
            confirmed: { DecisionOutcome($0.decision, reviewed: $1) }
        )
    }
}

/// What a screen says about stopping one task.
public enum StopAvailability: Equatable, Sendable {
    case offered
    /// The task runs and the role allows it, but it is closed here: the state of the capability.
    case closed(CapabilityState)
    /// Nothing to offer, or not for this role.
    case hidden
}

extension WorkspaceContext {
    public func stopAvailability(_ task: WorkTask) -> StopAvailability {
        guard task.mayStop(role: role) else { return .hidden }
        let state = capabilities.state(of: .work, child: "task_stop")
        switch state {
        case .on: return .offered
        case .forbidden: return .hidden
        case .off, .scopeRequired, .unsupported, .unknown: return .closed(state)
        }
    }

    /// Why the tasks of teams are closed here, or nil when they are open.
    public var teamTasksClosed: CapabilityState? {
        let state = capabilities.state(of: .work, child: "teams")
        return state.isUsable ? nil : state
    }
}
