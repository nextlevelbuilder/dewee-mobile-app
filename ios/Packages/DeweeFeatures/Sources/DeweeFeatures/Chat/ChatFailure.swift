import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation

/// Why a chat action did not finish, what the person can do next, and the request id to copy.
///
/// The recovery never resends a turn the Gateway may already have accepted: such a turn is
/// reconciled through history first (UX-AX standards, "never claim automatic blind retry on
/// uncertain effects").
public struct ChatFailure: Equatable, Sendable {
    public enum Kind: Equatable, Sendable, CaseIterable {
        /// No connection; nothing was sent.
        case offline
        /// The sign-in, membership or permission ended (or `chat.stopped`: access changed mid-reply).
        case accessEnded
        /// Too many requests; wait, then retry.
        case rateLimited
        /// The connection ended before the reply finished; history decides what was saved.
        case unknownOutcome
        /// Another reply is running in this chat, so this message was not taken.
        case replyInProgress
        /// The reply failed on the Gateway.
        case replyFailed
        /// The Gateway asks for a new chat (this one cannot continue).
        case startNewChat
        /// The workspace's AI provider needs the owner's attention.
        case providerSettings
        /// The stop request could not be confirmed.
        case stopUnconfirmed
        /// Earlier messages could not be read.
        case historyUnavailable
        /// A new chat's turn was accepted but its chat was never named, so this device cannot
        /// read it back; the chat list may already show it.
        case checkChats
    }

    public enum Recovery: Equatable, Sendable {
        /// The turn never reached the Gateway: sending it again is safe.
        case resend(String)
        /// The turn may have landed: read history, and only give the text back if it did not.
        case reconcile(String)
        /// Ask the Gateway to stop this chat's run again.
        case stopAgain
        /// Read the chat's history again.
        case reloadHistory
        /// Nothing to retry here; the sentence says what to do instead.
        case none
    }

    public let kind: Kind
    public let recovery: Recovery
    public let requestID: String?
    /// How long the server asked to wait before the next try.
    public let retryAfterSeconds: Int?

    public init(kind: Kind, recovery: Recovery, requestID: String?, retryAfterSeconds: Int? = nil) {
        self.kind = kind
        self.recovery = recovery
        self.requestID = requestID
        self.retryAfterSeconds = retryAfterSeconds.flatMap { $0 > 0 ? $0 : nil }
    }

    /// A thrown error from a call. `mayHaveLanded` is true once the Gateway accepted the turn.
    static func from(_ error: Error, turnText: String?, mayHaveLanded: Bool) -> ChatFailure {
        let retry: Recovery = turnText.map { mayHaveLanded ? .reconcile($0) : .resend($0) } ?? .none
        if let auth = error as? AuthError {
            switch auth {
            case .refreshUnavailable(let relay): return from(relay, turnText: turnText, mayHaveLanded: mayHaveLanded)
            case .signedOut, .sessionEnded: return ChatFailure(kind: .accessEnded, recovery: .none, requestID: auth.requestID)
            }
        }
        guard let relay = error as? RelayError else {
            return ChatFailure(kind: mayHaveLanded ? .unknownOutcome : .replyFailed, recovery: retry, requestID: nil)
        }
        if relay.isOffline {
            return ChatFailure(kind: mayHaveLanded ? .unknownOutcome : .offline, recovery: retry, requestID: relay.requestID)
        }
        switch relay {
        case .streamEndedWithoutTerminal(let id):
            return ChatFailure(kind: .unknownOutcome, recovery: turnText.map(Recovery.reconcile) ?? .none, requestID: id)
        case .server(let status, _, _, let wait, let id) where status == 429:
            return ChatFailure(kind: .rateLimited, recovery: retry, requestID: id, retryAfterSeconds: wait)
        case .server(let status, _, _, _, let id) where status == 401 || status == 403 || status == 404:
            return ChatFailure(kind: .accessEnded, recovery: .none, requestID: id)
        case .server(409, "run_in_progress", _, _, let id):
            return ChatFailure(kind: .replyInProgress, recovery: retry, requestID: id)
        case .server(let status, _, _, _, let id) where mayHaveLanded && isUnsettled(status),
             .unexpectedStatus(let status, let id) where mayHaveLanded && isUnsettled(status):
            return ChatFailure(kind: .unknownOutcome, recovery: retry, requestID: id)
        case .transport, .decoding, .responseTooLarge:
            return ChatFailure(kind: mayHaveLanded ? .unknownOutcome : .replyFailed, recovery: retry, requestID: relay.requestID)
        default:
            return ChatFailure(kind: .replyFailed, recovery: retry, requestID: relay.requestID)
        }
    }

    /// Answers that can come back after the Gateway already accepted the turn: a server or proxy
    /// that failed (5xx) or gave up waiting (408). Every other refusal is about the request itself.
    static func isUnsettled(_ status: Int) -> Bool { status >= 500 || status == 408 }

    /// Transport failures after which the request provably never left the device: no route,
    /// DNS, connect or TLS handshake failure. Any other transport failure (a timeout, a reset or
    /// a connection lost after connecting) may have reached the Gateway.
    static let neverSentTransportCodes: Set<Int> = [
        URLError.notConnectedToInternet.rawValue,
        URLError.dataNotAllowed.rawValue,
        URLError.internationalRoamingOff.rawValue,
        URLError.cannotFindHost.rawValue,
        URLError.dnsLookupFailed.rawValue,
        URLError.cannotConnectToHost.rawValue,
        URLError.secureConnectionFailed.rawValue,
        URLError.serverCertificateUntrusted.rawValue,
        URLError.serverCertificateHasBadDate.rawValue,
        URLError.serverCertificateHasUnknownRoot.rawValue,
        URLError.serverCertificateNotYetValid.rawValue,
        URLError.clientCertificateRejected.rawValue,
        URLError.clientCertificateRequired.rawValue,
        -1022, // App Transport Security refused the address; the name is missing on Linux.
    ]

    /// Whether a failure to open a chat stream, before any stream handle exists, may still have
    /// let the turn reach the Gateway. Then the turn is reconciled through history, never resent.
    static func streamOpenMayHaveLanded(_ error: Error) -> Bool {
        // Without a usable sign-in no request was made.
        if error is AuthError { return false }
        guard let relay = error as? RelayError else { return true }
        switch relay {
        case .transport(let code, _):
            return !neverSentTransportCodes.contains(code)
        case .server(let status, _, _, _, _), .unexpectedStatus(let status, _):
            return isUnsettled(status)
        case .invalidInput:
            return false
        case .decoding, .streamEndedWithoutTerminal, .responseTooLarge:
            return true
        }
    }

    /// A `chat.error` frame. The run started, so an accepted turn is reconciled, never resent.
    static func from(frame: ChatStreamFailure, turnText: String, requestID: String) -> ChatFailure {
        let retry: Recovery = frame.turnAccepted ? .reconcile(turnText) : .resend(turnText)
        switch frame.recoveryAction {
        case "retry":
            return ChatFailure(kind: frame.turnAccepted ? .unknownOutcome : .replyFailed, recovery: retry, requestID: requestID)
        case "wait_and_retry":
            return ChatFailure(
                kind: .rateLimited, recovery: retry, requestID: requestID, retryAfterSeconds: frame.retryAfterSeconds)
        case "start_new_chat":
            return ChatFailure(kind: .startNewChat, recovery: .none, requestID: requestID)
        case "review_provider_settings", "contact_workspace_admin":
            return ChatFailure(kind: .providerSettings, recovery: .none, requestID: requestID)
        default:
            // `continue_in_chat` and any action this app does not know: nothing is acted on, but an
            // accepted turn may still be read back from history.
            return ChatFailure(kind: .replyFailed, recovery: frame.turnAccepted ? .reconcile(turnText) : .none, requestID: requestID)
        }
    }

    public var canRetry: Bool { recovery != .none }
}

extension AuthError {
    var requestID: String? {
        switch self {
        case .sessionEnded(let id): return id
        case .refreshUnavailable(let relay): return relay.requestID
        case .signedOut: return nil
        }
    }
}
