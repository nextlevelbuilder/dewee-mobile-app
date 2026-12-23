import Foundation

/// What a failed request means for the person, and so which next step a screen offers.
public enum RelayErrorKind: String, CaseIterable, Equatable, Sendable {
    /// The sign-in is missing, expired or revoked: sign in again.
    case signedOut
    /// Signed in, but this account or this sign-in may not do this.
    case denied
    /// The account cannot use this workspace any more: pick another one.
    case notMember
    /// It does not exist, or is not visible to this account.
    case notFound
    /// This server does not offer it.
    case unsupported
    /// The server refused the request itself.
    case invalid
    /// It changed meanwhile, or something else is in the way: read the live state.
    case conflict
    /// Too many requests: wait, then try again.
    case rateLimited
    /// The server or something it needs cannot answer now.
    case unavailable
    /// The device could not reach the server.
    case offline
    /// Anything else, including an answer that never came or could not be read.
    case unknown

    /// By the server's code first. A code this app does not know is read by its HTTP status.
    public init(status: Int, code: String) {
        self = Self.byCode[code] ?? Self.init(status: status)
    }

    public init(status: Int) {
        switch status {
        case 401: self = .signedOut
        case 403: self = .denied
        case 404, 410: self = .notFound
        case 409: self = .conflict
        case 400, 413, 415, 422: self = .invalid
        case 405, 501: self = .unsupported
        case 429: self = .rateLimited
        case 502, 503, 504: self = .unavailable
        default: self = .unknown
        }
    }

    private static let byCode: [String: RelayErrorKind] = {
        let table: [(RelayErrorKind, [String])] = [
            (.signedOut, [
                "unauthenticated", "token_expired", "token_revoked", "invalid_grant",
                "UNAUTHENTICATED", "IDENTITY_REQUIRED", "IDENTITY_LINK_REQUIRED", "LINK_EXPIRED", "LINK_REVOKED", "NOT_PAIRED",
            ]),
            (.denied, [
                "forbidden", "origin_not_allowed", "scope_required", "invalid_scope", "file_forbidden",
                "workspace_approvals_forbidden", "interaction_forbidden",
                "UNAUTHORIZED", "PERMISSION_DENIED", "POLICY_DENIED", "IDENTITY_CONFLICT", "resource_grant_provider_not_granted",
            ]),
            (.notMember, ["membership_suspended", "workspace_inactive", "TENANT_ACCESS_REVOKED"]),
            (.notFound, ["not_found", "file_not_found", "NOT_FOUND", "TENANT_NOT_FOUND"]),
            (.unsupported, [
                "unsupported", "invalid_client", "unsupported_grant_type", "client_unavailable", "google_client_not_configured",
                "NOT_IMPLEMENTED", "INCOMPATIBLE_VERSION", "CLIENT_OUTDATED", "METHOD_NOT_FOUND",
            ]),
            (.invalid, [
                "invalid_request", "media_type_refused", "file_too_large", "source_schema_mismatch",
                "INVALID_REQUEST", "TENANT_SELECTION_REQUIRED", "REQUEST_TOO_LARGE", "IDEMPOTENCY_KEY_REUSED",
                "IDEMPOTENCY_KEY_INVALID",
            ]),
            (.conflict, [
                "conflict", "run_in_progress", "response_conflict", "approval_conflict", "approval_expired",
                "interaction_conflict", "action_closed", "source_not_connected", "google_no_pending_connection",
                "google_confirmation_expired",
            ]),
            (.rateLimited, ["rate_limited", "source_rate_limited", "RATE_LIMITED", "RESOURCE_EXHAUSTED"]),
            (.unavailable, [
                "workspace_not_ready", "runtime_unavailable", "runtime_session_scope_unavailable", "app_db_unavailable",
                "source_unavailable", "google_handoff_unavailable", "google_picker_unavailable",
                "UNAVAILABLE", "SOURCE_UNAVAILABLE", "AGENT_TIMEOUT", "WORKSPACE_UNCONFIRMED",
            ]),
            // A decision whose result nobody knows is never "try again": the live state is read first.
            (.unknown, [
                "internal_error", "decision_outcome_unknown",
                "INTERNAL", "ALREADY_EXISTS", "VERSION_CONFLICT", "SESSION_CONFLICT", "FAILED_PRECONDITION", "NOT_LINKED",
                "IDEMPOTENCY_IN_PROGRESS", "CHALLENGE_REQUIRED", "CANCELLED",
            ]),
        ]
        return Dictionary(uniqueKeysWithValues: table.flatMap { kind, codes in codes.map { ($0, kind) } })
    }()

    /// Whether asking again can help a read. A write is never repeated on this alone: it needs the
    /// same idempotency key, or a look at the live state first.
    public var mayRetryRead: Bool {
        switch self {
        case .rateLimited, .unavailable, .offline: return true
        default: return false
        }
    }
}

extension RelayError {
    public var kind: RelayErrorKind {
        if isOffline { return .offline }
        switch self {
        case .server(let status, let code, _, _, _): return RelayErrorKind(status: status, code: code)
        case .unexpectedStatus(let status, _): return RelayErrorKind(status: status)
        case .invalidInput: return .invalid
        default: return .unknown
        }
    }

    /// Whether the relay certainly did nothing with a write that failed this way. False means the
    /// write may have happened: repeat it only with the same idempotency key, or read the live state.
    public var writeCertainlyRefused: Bool {
        switch self {
        case .invalidInput: return true
        case .server(let status, let code, _, _, _):
            return (400..<500).contains(status) && status != 408 && !Self.unsettledCodes.contains(code)
        default: return false
        }
    }

    /// Refusals of this request that leave open what an earlier request with the same key did.
    private static let unsettledCodes: Set<String> = [
        "decision_outcome_unknown", "idempotency_key_reused", "IDEMPOTENCY_KEY_REUSED", "IDEMPOTENCY_IN_PROGRESS",
    ]
}
