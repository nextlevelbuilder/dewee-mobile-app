import DeweeCore
import DeweeNetworking
import Foundation

/// What the server says about a chat's run. Only a clear answer is acted on.
enum ChatRunAnswer: Equatable {
    case running(runID: String?)
    case idle
    /// No readable answer: it says nothing about the run, so a run shown stays shown.
    case unknown(retryAfter: Int?)
    /// This server or sign-in does not answer for this chat; it is not asked again.
    case refused

    init(_ status: ChatSessionStatus) {
        self = status.running ? .running(runID: status.runID) : .idle
    }

    init(_ error: Error) {
        let failure = LoadFailure(error)
        switch failure.kind {
        case .unsupported, .notFound, .denied, .notMember, .signedOut:
            self = .refused
        case .invalid, .conflict, .rateLimited, .unavailable, .offline, .unknown:
            var wait: Int?
            if case .server(_, _, _, let seconds, _)? = (error as? RelayFailure)?.relayError { wait = seconds }
            self = .unknown(retryAfter: wait)
        }
    }
}

/// How long to wait between two status reads: five seconds, doubling to thirty, and never less than
/// the server asked for.
struct ChatRunBackoff {
    static let first: TimeInterval = 5
    static let longest: TimeInterval = 30
    private var next = first

    mutating func delay(retryAfter: Int? = nil) -> TimeInterval {
        defer { next = min(next * 2, Self.longest) }
        return max(next, TimeInterval(retryAfter ?? 0))
    }
}
