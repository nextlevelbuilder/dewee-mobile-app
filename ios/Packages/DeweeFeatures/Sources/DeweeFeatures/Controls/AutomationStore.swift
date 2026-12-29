import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The open workspace's background work and today's spend, with Pause all and Resume.
///
/// The state shown is always what the server said. After a write it is read again. A write whose
/// answer is unclear is never sent as new by itself: the state is read, and only the person's
/// "Try again" repeats it, with the same key.
@MainActor
@Observable
public final class AutomationStore: WorkspaceStore {
    public enum Action: Equatable, Sendable {
        case pauseAll, resume

        fileprivate var pauses: Bool { self == .pauseAll }
    }

    public struct Problem: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// The daily spending limit is reached, so nothing can resume yet.
            case spendExhausted
            /// Another pause or resume is running.
            case busy
            /// The server refused; nothing was done.
            case refused(RelayErrorKind)
            /// The answer was unclear, and the live state shows it did not take effect.
            case notDone
            /// The answer was unclear and the live state could not be read.
            case unconfirmed
        }

        public let action: Action
        public let kind: Kind
        public let requestID: String?
        /// Whether "Try again" repeats the same request.
        public var mayRetry: Bool { kind == .notDone || kind == .unconfirmed }
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var state: AutomationState?
    public private(set) var staleFailure: LoadFailure?
    public private(set) var inFlight: Action?
    public private(set) var problem: Problem?

    private let context: WorkspaceContext
    private let makeKey: @Sendable () -> String
    @ObservationIgnored private var retryKey: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext, makeKey: @escaping @Sendable () -> String = { IdempotencyKey.make() }) {
        self.context = context
        self.makeKey = makeKey
    }

    /// The workspace has these controls switched off, so they are not offered.
    public var isSwitchedOff: Bool {
        if case .failed(let failure) = phase { return failure.code == "client_unavailable" }
        return false
    }

    public var isPaused: Bool { state?.active == true }

    public func refresh() async { _ = await read() }

    public func close() {
        isClosed = true
        generation += 1
        state = nil
        staleFailure = nil
        inFlight = nil
        problem = nil
        retryKey = nil
        phase = .loading
    }

    public func dismissProblem() {
        problem = nil
        retryKey = nil
    }

    /// A new action the person confirmed, with a new key.
    public func perform(_ action: Action) async {
        guard inFlight == nil, state?.canManage == true else { return }
        await send(action, key: makeKey())
    }

    /// Repeats the last request whose outcome was unclear, with its key.
    public func retry() async {
        guard inFlight == nil, let problem, problem.mayRetry, let retryKey else { return }
        await send(problem.action, key: retryKey)
    }

    private func send(_ action: Action, key: String) async {
        inFlight = action
        problem = nil
        retryKey = nil
        defer { if !isClosed { inFlight = nil } }
        do {
            let answer = try await context.whileCurrent {
                switch action {
                case .pauseAll:
                    try await $0.relay.pauseAllAutomations(
                        workspaceID: $0.workspaceID, reason: nil, idempotencyKey: key, tokens: $0.tokens)
                case .resume:
                    try await $0.relay.resumeAutomations(workspaceID: $0.workspaceID, idempotencyKey: key, tokens: $0.tokens)
                }
            }
            guard !isClosed, let answer else { return }
            // The write's answer has no spend and no running count, so the state is read again.
            if await read() { return }
            guard !isClosed else { return }
            state = answer
            phase = .loaded
        } catch {
            guard !isClosed else { return }
            await failed(action, key: key, error: error)
        }
    }

    private func failed(_ action: Action, key: String, error: Error) async {
        let failure = LoadFailure(error)
        // Without a usable sign-in the request never left.
        let certainlyRefused = error is AuthError || (error as? RelayFailure)?.relayError.writeCertainlyRefused == true
        let readAgain = await read()
        guard !isClosed else { return }
        let kind: Problem.Kind
        if certainlyRefused {
            switch failure.code {
            case "workspace_spend_exhausted": kind = .spendExhausted
            case "conflict": kind = .busy
            default: kind = .refused(failure.kind)
            }
        } else {
            if readAgain, state?.active == action.pauses { return }
            kind = readAgain ? .notDone : .unconfirmed
            retryKey = key
        }
        problem = Problem(action: action, kind: kind, requestID: failure.requestID)
    }

    private func read() async -> Bool {
        generation += 1
        let generation = generation
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.automationStatus(workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard generation == self.generation, let answer else { return false }
            state = answer
            staleFailure = nil
            phase = .loaded
            return true
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return false }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess, failure.code != "client_unavailable" {
                staleFailure = failure
            } else {
                state = nil
                phase = .failed(failure)
            }
            return false
        }
    }
}
