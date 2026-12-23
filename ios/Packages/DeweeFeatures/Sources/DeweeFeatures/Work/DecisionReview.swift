import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// How one kind of request is read, checked and answered. The flow around it is the same for an
/// approval, a question, a team task and stopping a task.
struct DecisionRules<Subject: Equatable & Sendable, Answer: Equatable & Sendable>: Sendable {
    /// Reads the subject as it is now.
    let read: @Sendable (WorkspaceContext) async throws -> Subject
    /// Whether what the person read (first) still describes the live subject (second). A settled
    /// subject has nothing left to decide about, so there it does.
    let isSameRequest: @Sendable (Subject, Subject) -> Bool
    /// How the subject was settled, seen from one answer; nil while it still waits.
    let settled: @Sendable (Answer, Subject) -> DecisionOutcome?
    /// Why this answer cannot be sent for an open subject; nil when it can.
    let blocked: @Sendable (WorkspaceContext, Answer, Subject, Date) -> DecisionOutcome?
    /// Sends the answer for what the person read, under an idempotency key.
    let send: @Sendable (WorkspaceContext, Answer, Subject, String) async throws -> Subject
    /// Reads the server's answer to `send`.
    let confirmed: @Sendable (Answer, Subject) -> DecisionOutcome
    /// Whether an earlier run without a known result rules this answer out.
    var isHeldByEarlierRun: @Sendable (Answer) -> Bool = { _ in false }
}

/// One request a person reads and answers.
///
/// The person decides about `subject`, exactly as they read it. Right before sending it is read again:
/// if it changed, ran out or was settled meanwhile, nothing is sent. An answer whose outcome is unknown
/// is never sent again as new: the live state is read, and only a request that still waits can be sent
/// again, with the same idempotency key. The feature's store keeps the review, so leaving the screen
/// neither loses the outcome nor allows a second answer while one is on its way.
@MainActor
@Observable
public final class DecisionReview<Subject: Equatable & Sendable, Answer: Equatable & Sendable> {
    /// What the person reads, and what an answer is about. Nil until the first read.
    public private(set) var subject: Subject?
    /// Why the last read failed. With a `subject`, that may be out of date.
    public private(set) var failure: LoadFailure?
    public private(set) var isLoading = false
    /// The answer on its way.
    public private(set) var sending: Answer?
    /// What became of the last answer, and which answer that was.
    public private(set) var result: DecisionResult?
    public private(set) var answered: Answer?
    /// The last answer's outcome is unknown and the request still waits, so it may be sent again.
    public private(set) var canSendAgain = false
    /// The outcome is unknown and the live state is being read.
    public private(set) var isChecking = false
    /// Earlier runs of the same command that never reported a result.
    public private(set) var earlierRuns: [PriorApproval]?

    /// The request as it is now, when it is not the one the person read.
    private var replacement: Subject?

    private struct Attempt {
        let answer: Answer
        let reviewed: Subject
        let key: String
    }

    /// The write nobody has confirmed.
    @ObservationIgnored private var unconfirmed: Attempt?
    @ObservationIgnored private var turn = 0

    private let context: WorkspaceContext
    private let rules: DecisionRules<Subject, Answer>
    private let clock: @Sendable () -> Date
    @ObservationIgnored private let onLive: @MainActor (Subject) -> Void
    @ObservationIgnored private let onGone: @MainActor () -> Void

    init(
        _ context: WorkspaceContext, rules: DecisionRules<Subject, Answer>, clock: @escaping @Sendable () -> Date,
        onLive: @escaping @MainActor (Subject) -> Void, onGone: @escaping @MainActor () -> Void = {}
    ) {
        self.context = context
        self.rules = rules
        self.clock = clock
        self.onLive = onLive
        self.onGone = onGone
    }

    /// The request is not the one the person read, so it takes no answer until they read it again.
    public var hasChanged: Bool { replacement != nil }

    /// Whether `answer` may be sent for what is on screen. The server decides in the end.
    public func mayAnswer(_ answer: Answer, at now: Date) -> Bool {
        guard let subject, replacement == nil, sending == nil, !isChecking, result?.outcome != .gone else { return false }
        if earlierRuns != nil, rules.isHeldByEarlierRun(answer) { return false }
        return rules.settled(answer, subject) == nil && rules.blocked(context, answer, subject, now) == nil
    }

    /// Reads the request, or reads it again. What was read is never swapped for something else to
    /// decide about; that waits for `reviewAgain()`. While an outcome is unknown this checks it.
    public func refresh() async {
        guard sending == nil, !isChecking else { return }
        if unconfirmed != nil {
            await checkOutcome()
            return
        }
        let turn = nextTurn()
        isLoading = true
        let answer = await readLive()
        guard turn == self.turn else { return }
        isLoading = false
        guard let answer else { return }
        switch answer {
        case .success(let live):
            failure = nil
            if case .refused = result?.outcome { result = nil }
            show(live)
            if replacement != nil { result = DecisionResult(outcome: .changed) }
        case .failure(let failure):
            // The screen went away, which says nothing about the server.
            guard !Task.isCancelled else { return }
            if failure.endsAccess {
                subject = nil
                replacement = nil
                if failure.kind == .notFound { onGone() }
            }
            self.failure = failure
        }
    }

    /// Shows the request as it is now, so the person can read and decide about that.
    public func reviewAgain() {
        guard let replacement else { return }
        subject = replacement
        self.replacement = nil
        result = nil
    }

    /// Reads the request again and, if it is still the one the person read, sends their answer.
    public func decide(_ answer: Answer) async {
        guard mayAnswer(answer, at: clock()), let reviewed = subject else { return }
        let rules = rules
        let repeated = unconfirmed.flatMap { attempt in
            attempt.answer == answer && rules.isSameRequest(attempt.reviewed, reviewed) ? attempt : nil
        }
        let hadUnconfirmed = unconfirmed != nil
        let previous = result
        let turn = nextTurn()
        isLoading = false
        sending = answer
        answered = answer
        result = nil
        canSendAgain = false
        defer { if turn == self.turn { sending = nil } }

        guard let read = await readLive(), turn == self.turn else { return }
        switch read {
        case .failure(let failure):
            if failure.kind == .notFound {
                gone(requestID: failure.requestID)
            } else if hadUnconfirmed {
                // Nothing was sent this time, but the earlier answer may still have been taken.
                result = DecisionResult(outcome: .unknown, requestID: failure.requestID ?? previous?.requestID)
            } else {
                result = DecisionResult(outcome: .refused(failure.kind, reason: nil), requestID: failure.requestID)
            }
            return
        case .success(let live):
            if let settled = rules.settled(answer, live) {
                unconfirmed = nil
                take(live)
                // The same end state, but this answer was not what brought it about.
                let outcome = settled == .resolved && repeated == nil ? .resolvedElsewhere : settled
                result = DecisionResult(outcome: outcome)
                return
            }
            show(live)
            if replacement != nil {
                unconfirmed = nil
                result = DecisionResult(outcome: .changed)
                return
            }
            if let blocked = rules.blocked(context, answer, live, clock()) {
                unconfirmed = nil
                result = DecisionResult(outcome: blocked)
                return
            }
        }

        let attempt = repeated ?? Attempt(answer: answer, reviewed: reviewed, key: IdempotencyKey.make())
        unconfirmed = attempt
        do {
            let live = try await context.whileCurrent { try await rules.send($0, answer, attempt.reviewed, attempt.key) }
            guard turn == self.turn, let live else { return }
            let outcome = rules.confirmed(answer, live)
            if outcome == .unknown {
                await settle(attempt, DecisionResult(outcome: .unknown), turn)
            } else {
                unconfirmed = nil
                take(live)
                result = DecisionResult(outcome: outcome)
            }
        } catch {
            guard turn == self.turn else { return }
            let failed = DecisionResult(failure: error)
            switch failed.outcome {
            case .unknown:
                await settle(attempt, failed, turn)
            case .refused where repeated != nil:
                // Only this repeat was refused; that says nothing about the first try.
                await settle(attempt, DecisionResult(outcome: .unknown, requestID: failed.requestID), turn)
            case .gone:
                gone(requestID: failed.requestID)
            default:
                unconfirmed = nil
                if case .earlierRunUnknown(let runs) = failed.outcome { earlierRuns = runs }
                result = failed
                await readAfterRefusal(answer, failed, turn)
            }
        }
    }

    /// Sends the unconfirmed answer again with its own key. Offered only after a check showed that the
    /// request still waits.
    public func sendAgain() async {
        guard canSendAgain, let unconfirmed else { return }
        await decide(unconfirmed.answer)
    }

    /// Reads the live state to find out what became of an answer whose outcome is unknown.
    public func checkOutcome() async {
        guard sending == nil, !isChecking, let unconfirmed, let result else { return }
        await settle(unconfirmed, result, nextTurn())
    }

    func close() {
        turn += 1
        subject = nil
        replacement = nil
        failure = nil
        result = nil
        answered = nil
        sending = nil
        unconfirmed = nil
        earlierRuns = nil
        isLoading = false
        isChecking = false
        canSendAgain = false
    }

    private func nextTurn() -> Int {
        turn += 1
        return turn
    }

    /// Reads the live state after an unknown outcome. Without an answer the outcome stays unknown.
    private func settle(_ attempt: Attempt, _ unknown: DecisionResult, _ turn: Int) async {
        result = unknown
        canSendAgain = false
        isChecking = true
        defer { if turn == self.turn { isChecking = false } }
        guard let read = await readLive(), turn == self.turn else { return }
        switch read {
        case .success(let live):
            failure = nil
            if let settled = rules.settled(attempt.answer, live) {
                unconfirmed = nil
                take(live)
                result = DecisionResult(outcome: settled, requestID: settled == .resolved ? nil : unknown.requestID)
                return
            }
            show(live)
            if replacement != nil {
                unconfirmed = nil
                result = DecisionResult(outcome: .changed, requestID: unknown.requestID)
            } else {
                canSendAgain = rules.blocked(context, attempt.answer, live, clock()) == nil
            }
        case .failure(let failure):
            if failure.kind == .notFound { gone(requestID: failure.requestID) } else { self.failure = failure }
        }
    }

    /// The server refused the answer; shows what the request is now.
    private func readAfterRefusal(_ answer: Answer, _ refused: DecisionResult, _ turn: Int) async {
        guard let read = await readLive(), turn == self.turn, case .success(let live) = read else { return }
        guard refused.outcome == .changed else {
            if rules.settled(answer, live) == nil { show(live) } else { take(live) }
            return
        }
        if let settled = rules.settled(answer, live) {
            take(live)
            result = DecisionResult(
                outcome: settled == .resolved ? .resolvedElsewhere : settled, requestID: refused.requestID)
        } else {
            replacement = live
            onLive(live)
        }
    }

    /// Puts a live read on screen, or beside it when it is something else to decide about.
    private func show(_ live: Subject) {
        if let subject, !rules.isSameRequest(subject, live) {
            replacement = live
        } else {
            replacement = nil
            subject = live
        }
        onLive(live)
    }

    /// Puts a settled request on screen; there is nothing left to decide about.
    private func take(_ live: Subject) {
        replacement = nil
        subject = live
        onLive(live)
    }

    private func gone(requestID: String?) {
        unconfirmed = nil
        result = DecisionResult(outcome: .gone, requestID: requestID)
        onGone()
    }

    /// Nil when the workspace closed meanwhile.
    private func readLive() async -> Result<Subject, LoadFailure>? {
        do {
            return try await context.whileCurrent(rules.read).map { .success($0) }
        } catch {
            return .failure(LoadFailure(error))
        }
    }
}

/// What a person wrote to go with an answer.
public enum DecisionText {
    /// The text as it will be sent, or nil when it is empty or longer than the server takes.
    public static func prepared(_ text: String, limit: Int) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.utf16.count > limit ? nil : text
    }
}
