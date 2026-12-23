import DeweeCore
import DeweeFeatures
import DeweeNetworking
import SwiftUI

/// What a screen says once the server confirmed an answer, and when there was nothing left to answer.
protocol AnswerCopy {
    var confirmed: LocalizedStringResource { get }
    static var alreadySettled: LocalizedStringResource { get }
}

extension ApprovalAnswer: AnswerCopy {
    var confirmed: LocalizedStringResource {
        switch self {
        case .approve: "Approved. The agent goes ahead."
        case .deny: "Denied. The agent was told no."
        }
    }

    static var alreadySettled: LocalizedStringResource {
        "This was already decided, so your answer wasn't recorded."
    }
}

extension InteractionAnswer: AnswerCopy {
    var confirmed: LocalizedStringResource {
        switch self {
        case .approve: "Approved. The agent goes ahead."
        case .deny: "Denied. The agent was told no."
        case .askMore: "The agent was asked for more details. This request stays open."
        case .respond: "Answer sent. The agent continues with it."
        }
    }

    static var alreadySettled: LocalizedStringResource {
        "This was already decided, so your answer wasn't recorded."
    }
}

extension TeamTaskAnswer: AnswerCopy {
    var confirmed: LocalizedStringResource {
        switch self {
        case .approve: "Approved. The task is done."
        case .reject: "Rejected. The task left review and was cancelled."
        }
    }

    static var alreadySettled: LocalizedStringResource {
        "This task was already reviewed, so your answer wasn't recorded."
    }
}

extension TaskStop: AnswerCopy {
    var confirmed: LocalizedStringResource { "The task was stopped." }
    static var alreadySettled: LocalizedStringResource { "The task had already ended, so there was nothing to stop." }
}

extension DecisionResult {
    /// One plain sentence. It never says that something was done unless the server confirmed it.
    func message<Answer: AnswerCopy>(for answer: Answer?, canSendAgain: Bool) -> LocalizedStringResource {
        switch outcome {
        case .resolved: answer?.confirmed ?? "The server confirmed it."
        case .resolvedElsewhere: Answer.alreadySettled
        case .expired: "This ran out of time, so nothing was recorded."
        case .changed: "This changed after you opened it, so nothing was recorded. Read it again before you decide."
        case .withdrawn: "Nothing waits for an answer here any more, so nothing was recorded."
        case .earlierRunUnknown:
            "An earlier run of this command started and never reported a result, so it may already have happened. It can't be approved from this app. You can deny it, or check the earlier run in Dewee on the web."
        case .gone: "This isn't here any more. It was removed, or you can no longer see it."
        case .refused(let kind, let reason): refusal(kind, reason: reason)
        case .unknown:
            canSendAgain
                ? "We couldn't confirm that this arrived, and it is still open. You can send the same answer again; it never counts twice."
                : "We couldn't confirm what happened. Nothing is sent again by itself."
        }
    }

    private func refusal(_ kind: RelayErrorKind, reason: String?) -> LocalizedStringResource {
        if reason == "retry_budget_exhausted" {
            return "This task has no retries left, so the server didn't accept this. Nothing was recorded."
        }
        switch kind {
        case .offline: return "You're offline, so nothing was sent."
        case .signedOut: return "Your session ended, so nothing was recorded. Sign in again, then decide."
        case .notMember: return "You're no longer a member of this workspace, so nothing was recorded."
        case .denied: return "The server doesn't let your account do this. Nothing was recorded."
        case .unsupported: return "This server doesn't take this from the app yet. You can use Dewee on the web."
        case .rateLimited: return "Too many requests right now, so nothing was recorded. Try again in a moment."
        case .notFound, .invalid, .conflict, .unavailable, .unknown:
            return "The server didn't accept this. Nothing was recorded."
        }
    }

    var systemImage: String {
        switch outcome {
        case .resolved: "checkmark.circle"
        case .expired: "clock.badge.xmark"
        case .changed: "arrow.triangle.2.circlepath"
        case .unknown, .earlierRunUnknown: "questionmark.circle"
        case .resolvedElsewhere, .withdrawn, .gone: "info.circle"
        case .refused: "exclamationmark.triangle"
        }
    }
}

/// Why approving is closed while denying is still possible. It never tells anyone to find another
/// admin: a workspace can have one owner and nobody else.
func approveBlockedText(_ reason: String?) -> LocalizedStringResource {
    switch reason {
    case "requester_cannot_decide":
        "You asked for this yourself, and this workspace doesn't let people approve their own requests. You can still deny it."
    case "draft_changed":
        "The draft changed after this was requested, so it can't be approved. You can still deny it."
    case "optimizer_draft", "invalid_scope":
        "This can only be approved in Dewee on the web. You can still deny it here."
    case nil:
        "The server didn't send the full command, so it can't be approved here. You can still deny it."
    default:
        "The server doesn't allow approving this. You can still deny it."
    }
}

extension ApprovalProgress {
    var label: LocalizedStringResource {
        switch self {
        case .waiting: "Waiting for a decision"
        case .approved: "Approved"
        case .running: "Approved, running now"
        case .completed: "Approved, done"
        case .failed: "Approved, but it failed"
        case .outcomeUnknown: "Approved, outcome unknown"
        case .denied: "Denied"
        case .expired: "Ran out of time"
        case .unknown: "Status unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .waiting: "hourglass"
        case .approved, .completed: "checkmark.circle"
        case .running: "circle.dotted"
        case .failed: "xmark.octagon"
        case .denied: "hand.raised"
        case .expired: "clock.badge.xmark"
        case .outcomeUnknown, .unknown: "questionmark.circle"
        }
    }
}

extension InteractionState {
    var label: LocalizedStringResource {
        switch self {
        case .pending: "Waiting for a decision"
        case .approved: "Approved"
        case .executing: "Approved, running now"
        case .completed: "Approved, done"
        case .failed: "Approved, but it failed"
        case .denied: "Denied"
        case .responded: "Answered"
        case .expired: "Ran out of time"
        case .cancelled: "Cancelled"
        case .revoked: "Withdrawn"
        case .unknown: "Status unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "hourglass"
        case .approved, .completed, .responded: "checkmark.circle"
        case .executing: "circle.dotted"
        case .failed: "xmark.octagon"
        case .denied: "hand.raised"
        case .expired: "clock.badge.xmark"
        case .cancelled, .revoked: "minus.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

/// A risk the server named, in words. One new to this app is never read as low; an empty one is nil.
@MainActor func riskText(_ risk: String) -> Text? {
    switch risk {
    case "": nil
    case "low": Text("Low risk")
    case "medium": Text("Medium risk")
    case "high": Text("High risk")
    case "critical": Text("Critical risk")
    case "external_send": Text("Sends outside the workspace")
    default: Text("Risk not clear, look closely")
    }
}
