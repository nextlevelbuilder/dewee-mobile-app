import DeweeCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Every failure of a relay call, each carrying the request id a person can copy for support.
public enum RelayError: Error, Equatable, Sendable {
    /// The relay answered with its error envelope.
    case server(status: Int, code: String, message: String, retryAfterSeconds: Int?, requestID: String)
    /// A non-2xx answer without a readable envelope (a proxy page, an older server's 404).
    case unexpectedStatus(status: Int, requestID: String)
    /// A 2xx answer whose body is not the expected shape.
    case decoding(requestID: String)
    /// No answer: offline, DNS, TLS, timeout, cancelled.
    case transport(code: Int, requestID: String)
    /// A chat stream closed without `message.completed`, `chat.error` or `chat.stopped`: the
    /// turn's outcome is unknown and must be reconciled, never assumed.
    case streamEndedWithoutTerminal(requestID: String)
    /// The answer passed the size this app reads; nothing of it was used.
    case responseTooLarge(requestID: String)
    /// Refused locally before sending (for example an unsafe path segment). No request id.
    case invalidInput(String)

    public var requestID: String? {
        switch self {
        case .server(_, _, _, _, let id), .unexpectedStatus(_, let id), .decoding(let id), .transport(_, let id),
             .streamEndedWithoutTerminal(let id), .responseTooLarge(let id):
            return id
        case .invalidInput:
            return nil
        }
    }

    public var status: Int? {
        switch self {
        case .server(let status, _, _, _, _), .unexpectedStatus(let status, _): return status
        default: return nil
        }
    }

    /// The device has no usable connection, as opposed to a server that answered.
    public var isOffline: Bool {
        guard case .transport(let code, _) = self else { return false }
        return [
            URLError.notConnectedToInternet.rawValue,
            URLError.networkConnectionLost.rawValue,
            URLError.dataNotAllowed.rawValue,
            URLError.internationalRoamingOff.rawValue,
            URLError.cannotFindHost.rawValue,
            URLError.cannotConnectToHost.rawValue,
            URLError.dnsLookupFailed.rawValue,
            URLError.timedOut.rawValue,
        ].contains(code)
    }

    /// Builds the error for a non-2xx answer. Prefers the server's echoed request id when present.
    static func from(status: Int, body: Data, response: HTTPURLResponse, sentRequestID: String) -> RelayError {
        let requestID = requestID(of: response, sent: sentRequestID)
        guard let envelope = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: body) else {
            return .unexpectedStatus(status: status, requestID: requestID)
        }
        return .server(
            status: status,
            code: envelope.error.code,
            message: envelope.error.message,
            retryAfterSeconds: envelope.error.retryAfterSeconds,
            requestID: requestID
        )
    }

    static func requestID(of response: HTTPURLResponse, sent: String) -> String {
        response.value(forHTTPHeaderField: RequestCorrelation.requestIDHeader).flatMap { $0.isEmpty ? nil : $0 } ?? sent
    }
}
