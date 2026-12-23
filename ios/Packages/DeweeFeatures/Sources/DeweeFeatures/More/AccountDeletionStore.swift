import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Deleting the account: what it does, the proof that it is the person, the request, and taking it
/// back. It belongs to the sign-in and works without any workspace.
///
/// The request has no idempotency key, so one whose result is unclear is never sent again by
/// itself: the server's own state is read, and only what it says is shown.
@MainActor
@Observable
public final class AccountDeletionStore {
    public enum Problem: Equatable, Sendable {
        case wrongCode, wrongPassword
        case codeExpired
        case tooManyAttempts
        case emailUnavailable
        /// The code may have been sent all the same.
        case codeUnconfirmed
        /// The account's workspaces changed; look at the consequences again.
        case consequencesChanged
        case nothingToCancel
        /// The answer was unclear, and the server's state shows that nothing was scheduled.
        case notScheduled
        /// The server still has the request.
        case notCancelled
        case failed(RelayErrorKind)
    }

    public struct Notice: Equatable, Sendable {
        public let problem: Problem
        public let requestID: String?
    }

    public enum CodeState: Equatable, Sendable {
        case notSent, sending
        case sent(expiresAt: Date?)
    }

    public enum Step: Equatable, Sendable {
        case reviewing
        case submitting, cancelling
        /// The server confirmed the request and ended every sign-in.
        case scheduled(for: Date?)
        case cancelled
        /// The request may have been taken. `signedOut` means this sign-in cannot find out any more.
        case unconfirmed(signedOut: Bool, requestID: String?)
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var plan: AccountDeletionPlan?
    public private(set) var staleFailure: LoadFailure?
    public private(set) var step: Step = .reviewing
    public private(set) var code: CodeState = .notSent
    public private(set) var notice: Notice?
    /// Workspaces the person agreed to close, one by one.
    public private(set) var confirmedWorkspaces: Set<String> = []
    public var understandsConsequences = false

    private let relay: any AccountRelay
    private let tokens: AccessTokenProviding
    private let isCurrent: @Sendable () async -> Bool
    @ObservationIgnored private var generation = 0

    public static let codeLength = 6

    /// - Parameter isCurrent: whether the person who opened this is still signed in.
    public init(relay: any AccountRelay, tokens: AccessTokenProviding, isCurrent: @escaping @Sendable () async -> Bool) {
        self.relay = relay
        self.tokens = SignedInTokens(tokens: tokens, isCurrent: isCurrent)
        self.isCurrent = isCurrent
    }

    public var isWorking: Bool { step == .submitting || step == .cancelling || code == .sending }

    // MARK: - Reading

    public func refresh() async {
        switch step {
        case .submitting, .cancelling, .scheduled: return
        case .unconfirmed: await checkAgain()
        case .reviewing, .cancelled: _ = await read()
        }
    }

    private func read() async -> LoadFailure? {
        generation += 1
        let generation = generation
        do {
            let plan = AccountDeletionPlan(try await relay.accountDeletion(tokens: tokens))
            guard generation == self.generation, await isCurrent() else { return LoadFailure(kind: .signedOut) }
            if let earlier = self.plan, earlier.workspaces != plan.workspaces {
                // What was agreed to is not what would happen now.
                confirmedWorkspaces = []
                understandsConsequences = false
            }
            self.plan = plan
            staleFailure = nil
            phase = .loaded
            return nil
        } catch {
            let failure = LoadFailure(error)
            guard generation == self.generation, !Task.isCancelled else { return failure }
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                plan = nil
                phase = .failed(failure)
            }
            return failure
        }
    }

    // MARK: - Agreeing

    public func setConfirmed(_ confirmed: Bool, workspaceID: String) {
        guard plan?.toConfirm.contains(where: { $0.id == workspaceID }) == true else { return }
        if confirmed { confirmedWorkspaces.insert(workspaceID) } else { confirmedWorkspaces.remove(workspaceID) }
    }

    /// Every consequence was agreed to and nothing stands in the way. The proof comes next.
    public var mayProve: Bool {
        guard let plan, step == .reviewing, staleFailure == nil, plan.pending == nil, !plan.isBlocked,
              !plan.proofMethods.isEmpty else { return false }
        return understandsConsequences && plan.toConfirm.allSatisfy { confirmedWorkspaces.contains($0.id) }
    }

    // MARK: - Proof

    public func sendCode() async {
        guard mayProve, code != .sending, plan?.proofMethods.contains(.emailedCode) == true else { return }
        code = .sending
        notice = nil
        do {
            let answer = try await relay.sendAccountDeletionCode(tokens: tokens)
            code = answer.sent ? .sent(expiresAt: answer.expiresAt?.date) : .notSent
            if !answer.sent { notice = Notice(problem: .emailUnavailable, requestID: nil) }
        } catch {
            let problem = Self.problem(error, proof: nil)
            let certain = (error as? RelayFailure)?.relayError.writeCertainlyRefused ?? (error is AuthError)
            if certain || problem == .emailUnavailable {
                code = .notSent
                notice = Notice(problem: problem, requestID: LoadFailure(error).requestID)
            } else {
                // A code may be on its way, so entering one is offered.
                code = .sent(expiresAt: nil)
                notice = Notice(problem: .codeUnconfirmed, requestID: LoadFailure(error).requestID)
            }
        }
    }

    /// Whether `proof` is worth sending. The server decides whether it is right.
    public static func isComplete(_ proof: AccountDeletionConfirmation.Proof) -> Bool {
        switch proof {
        case .emailedCode(let code): return code.utf8.count == codeLength && code.utf8.allSatisfy { (48...57).contains($0) }
        case .password(let password): return !password.isEmpty
        }
    }

    // MARK: - Request and cancel

    /// Asks the server to delete the account. The proof is used once and never kept.
    public func submit(_ proof: AccountDeletionConfirmation.Proof) async {
        guard mayProve, Self.isComplete(proof), let plan else { return }
        step = .submitting
        notice = nil
        do {
            let answer = try await relay.requestAccountDeletion(
                AccountDeletionConfirmation(proof: proof, confirmWorkspaceIDs: plan.confirmIDs), tokens: tokens)
            // Applied even when the sign-in ended meanwhile: the request itself ends every sign-in.
            if answer.request?.status == "pending" || answer.request?.scheduledFor?.date != nil {
                step = .scheduled(for: answer.request?.scheduledFor?.date)
            } else {
                await settleSubmission(requestID: nil)
            }
        } catch {
            let relayError = (error as? RelayFailure)?.relayError
            let failure = LoadFailure(error)
            // Without a usable sign-in nothing was sent. A request cut off on the way may have arrived.
            guard relayError?.writeCertainlyRefused ?? (error is AuthError) else {
                return await settleSubmission(requestID: failure.requestID)
            }
            let problem = Self.problem(error, proof: proof)
            if problem == .codeExpired { code = .notSent }
            if failure.kind == .signedOut, problem == .failed(.signedOut) {
                step = .reviewing
                self.plan = nil
                phase = .failed(failure)
                return
            }
            step = .reviewing
            notice = Notice(problem: problem, requestID: failure.requestID)
            if failure.kind == .conflict || problem == .consequencesChanged { _ = await read() }
        }
    }

    /// Reads what became of a request whose answer was unclear.
    public func checkAgain() async {
        guard case .unconfirmed(false, let requestID) = step else { return }
        await settleSubmission(requestID: requestID)
    }

    private func settleSubmission(requestID: String?) async {
        step = .submitting
        let failure = await read()
        if let failure {
            step = .unconfirmed(signedOut: failure.kind == .signedOut, requestID: requestID ?? failure.requestID)
        } else if plan?.pending != nil {
            step = .scheduled(for: plan?.pending?.scheduledFor?.date)
        } else {
            step = .reviewing
            notice = Notice(problem: .notScheduled, requestID: requestID)
        }
    }

    public func cancelDeletion() async {
        guard plan?.mayCancel == true, step == .reviewing else { return }
        step = .cancelling
        notice = nil
        var failed: Notice?
        var confirmed = false
        do {
            confirmed = try await relay.cancelAccountDeletion(tokens: tokens).request?.status == "cancelled"
        } catch {
            failed = Notice(problem: Self.problem(error, proof: nil), requestID: LoadFailure(error).requestID)
        }
        // The account is only kept when the server said so, or has no request any more.
        let failure = await read()
        if confirmed || (failure == nil && plan?.pending == nil) {
            step = .cancelled
            confirmedWorkspaces = []
            understandsConsequences = false
        } else {
            step = .reviewing
            notice = failed ?? Notice(problem: .notCancelled, requestID: failure?.requestID)
        }
    }

    private static func problem(_ error: Error, proof: AccountDeletionConfirmation.Proof?) -> Problem {
        guard let relayError = (error as? RelayFailure)?.relayError else { return .failed(LoadFailure(error).kind) }
        guard case .server(_, let code, _, _, _) = relayError else { return .failed(relayError.kind) }
        switch code {
        case "account_deletion_step_up_failed", "account_deletion_step_up_required":
            if case .password = proof { return .wrongPassword }
            return .wrongCode
        case "account_deletion_code_expired": return .codeExpired
        case "account_deletion_code_rate_limited", "rate_limited": return .tooManyAttempts
        case "account_deletion_email_unavailable", "account_deletion_email_failed": return .emailUnavailable
        case "account_deletion_workspaces_unconfirmed", "account_deletion_active_subscription",
             "account_deletion_sole_owner", "account_deletion_already_pending":
            return .consequencesChanged
        case "account_deletion_not_pending": return .nothingToCancel
        default: return .failed(relayError.kind)
        }
    }
}

/// Never hands the next person's token to a request the last one started.
private struct SignedInTokens: AccessTokenProviding {
    let tokens: AccessTokenProviding
    let isCurrent: @Sendable () async -> Bool

    func accessToken() async throws -> String {
        try await whileCurrent { try await tokens.accessToken() }
    }

    func refreshAfterUnauthorized(rejected: String) async throws -> String {
        try await whileCurrent { try await tokens.refreshAfterUnauthorized(rejected: rejected) }
    }

    private func whileCurrent(_ ask: () async throws -> String) async throws -> String {
        guard await isCurrent() else { throw AuthError.signedOut }
        let token = try await ask()
        guard await isCurrent() else { throw AuthError.signedOut }
        return token
    }
}
