import DeweeCore
import Foundation

public enum RunState: Equatable, Sendable {
    case running, completed, failed, cancelled, unknown
}

/// One step of a run as a screen shows it.
public struct RunStep: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case done, current, failed, stopped
        /// Open on the page that was read; how it went lies in steps that were not read.
        case unknown
    }

    public let id: String
    public let type: String
    /// The server's title or the tool's name; nil means a localized label for `type`.
    public let title: String?
    public let toolName: String?
    public let startedAt: Date?
    public internal(set) var endedAt: Date?
    public internal(set) var state: State
    /// It had no outcome of its own and was closed only because the run ended.
    public internal(set) var closedByRun = false
}

/// The recorded items of a run folded into steps: a tool call and its result become one step, and
/// steps left open by a finished run are closed to match it.
public struct RunView: Equatable, Sendable {
    public let steps: [RunStep]
    public let state: RunState
    /// The run's trace, when the server named one.
    public let traceID: String?

    /// Items carry no call id, so a result belongs to the earliest call of the same tool that still
    /// waits for one. Items are recorded in order, so this is exact unless one tool runs in parallel
    /// with itself.
    public init(_ timeline: RunTimeline) {
        var steps: [RunStep] = []
        var waiting: [Int] = []
        var run = RunState.unknown

        for item in timeline.items.items.sorted(by: { $0.sequence < $1.sequence }) {
            if item.type == "run.status" {
                run = Self.runState(item.status)
                continue
            }
            if item.type == "tool.result", let tool = item.toolName,
               let place = waiting.firstIndex(where: { steps[$0].toolName == tool }) {
                let index = waiting.remove(at: place)
                steps[index].state = Self.stepState(item.status) == .failed ? .failed : .done
                steps[index].endedAt = item.createdAt.date
                continue
            }
            if item.type == "tool.call" { waiting.append(steps.count) }
            steps.append(RunStep(
                id: item.id, type: item.type, title: item.title ?? item.toolName, toolName: item.toolName,
                startedAt: item.createdAt.date, endedAt: nil,
                state: item.type == "tool.call" ? .current : Self.stepState(item.status)
            ))
        }

        let closed: RunStep.State?
        switch run {
        case .completed: closed = .done
        case .failed: closed = .failed
        case .cancelled: closed = .stopped
        case .running, .unknown: closed = nil
        }
        // The end of the run and the results of open steps can lie past the page that was read, so
        // an open step is not shown as still going.
        if closed == nil, timeline.hasMore { run = .unknown }
        for index in steps.indices where steps[index].state == .current {
            if let closed {
                steps[index].state = closed
                steps[index].closedByRun = true
            } else if timeline.hasMore {
                steps[index].state = .unknown
            }
        }
        self.steps = steps
        state = run
        traceID = timeline.traceID
    }

    private static func runState(_ status: String?) -> RunState {
        switch status {
        case "started", "running": return .running
        case "completed": return .completed
        case "failed": return .failed
        case "cancelled": return .cancelled
        default: return .unknown
        }
    }

    private static func stepState(_ status: String?) -> RunStep.State {
        switch status {
        case "failed", "error": return .failed
        case "cancelled": return .stopped
        case "started", "running", "waiting": return .current
        default: return .done
        }
    }
}
