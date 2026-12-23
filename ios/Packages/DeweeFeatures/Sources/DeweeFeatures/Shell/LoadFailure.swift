import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation

/// Why something could not be read: what it means for the person, and the request id to copy.
public struct LoadFailure: Error, Equatable, Sendable {
    public let kind: RelayErrorKind
    /// The server's code, when it gave one. For support, never shown as an explanation.
    public let code: String?
    public let requestID: String?

    public init(kind: RelayErrorKind, code: String? = nil, requestID: String? = nil) {
        self.kind = kind
        self.code = code
        self.requestID = requestID
    }

    public init(_ error: Error) {
        switch error {
        case let failure as LoadFailure:
            self = failure
        case AuthError.refreshUnavailable(let relay):
            self.init(relay)
        case AuthError.sessionEnded(let requestID):
            self.init(kind: .signedOut, requestID: requestID)
        case AuthError.signedOut:
            self.init(kind: .signedOut)
        case let failure as RelayFailure:
            var code: String?
            if case .server(_, let value, _, _, _) = failure.relayError { code = value }
            self.init(kind: failure.relayError.kind, code: code, requestID: failure.relayError.requestID)
        default:
            self.init(kind: .unknown)
        }
    }

    /// The person may not see this any more, so what was shown of it goes too. A failure that says
    /// nothing about access (offline, a server problem) keeps the content on screen.
    public var endsAccess: Bool {
        switch kind {
        case .signedOut, .denied, .notMember, .notFound: return true
        case .unsupported, .invalid, .conflict, .rateLimited, .unavailable, .offline, .unknown: return false
        }
    }
}

/// How far a screen's first read is. Once content was read, a later failure is kept beside it.
public enum LoadPhase: Equatable, Sendable {
    case loading
    case loaded
    case failed(LoadFailure)
}
