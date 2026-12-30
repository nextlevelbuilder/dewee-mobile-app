import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Adding, changing or removing one spend cap.
///
/// The routes take no idempotency key and caps carry no version. So a new cap is never sent twice after
/// an unknown outcome, and a change or removal is sent only when the cap, read just before, is still the
/// one the person saw. The server alone decides who may, and what a cap stops.
@MainActor
@Observable
public final class SpendCapEditor {
    public enum Problem: Equatable, Sendable {
        /// No limit above zero, or one that is not an amount.
        case invalid
        /// It could not be shown to be unchanged, so nothing was sent.
        case stale
        case gone
        case followsAgentBudget
        case forbidden
        case signInAgain
        case unavailable
        case refused
        case rateLimited
        /// Nobody can say whether the change was made.
        case unknown
        /// Nobody can say whether the cap was added. It is not sent again from here.
        case createUnknown
    }

    public var window: UsageCapWindowLength = .month
    /// US dollars as typed, with the person's decimal separator.
    public var cost = ""
    public var tokens = ""
    public var isOn = true

    /// The cap being changed as last read; nil for a new one.
    public private(set) var cap: UsageCapPolicy?
    public private(set) var problem: Problem?
    public private(set) var isSending = false
    public private(set) var isDone = false

    private let context: WorkspaceContext
    private let separator: String
    private let reread: @Sendable @MainActor () async -> Void

    public init(
        _ context: WorkspaceContext, cap: UsageCapPolicy?, decimalSeparator: String = Locale.current.decimalSeparator ?? ".",
        reread: @escaping @Sendable @MainActor () async -> Void
    ) {
        self.context = context
        self.cap = cap
        separator = decimalSeparator
        self.reread = reread
        if let cap { take(cap) }
    }

    public var isNew: Bool { cap == nil }

    public var canSend: Bool {
        !isSending && !isDone && problem != .createUnknown && problem != .gone && problem != .followsAgentBudget
    }

    /// Adds the cap, or writes what the person changed.
    public func save() async {
        guard canSend else { return }
        let costKept = cap != nil && cost == shownCost(cap)
        let tokensKept = cap != nil && tokens == shownTokens(cap)
        // A limit left as the cap has it is neither sent nor checked: a cap with 0 stays editable.
        let micros = costKept ? nil : Self.limit(cost, places: 6, separator: separator)
        let count = tokensKept ? nil : Self.limit(tokens, places: 0, separator: separator)
        if (!costKept && micros == nil) || (!tokensKept && count == nil) || (cost.isBlank && tokens.isBlank) {
            problem = .invalid
            return
        }
        guard let shown = cap else {
            let input = UsageCapInput(
                window: window, maxTokens: count?.value, maxCostMicros: micros?.value,
                enabled: isOn)
            await write {
                _ = try await $0.relay.createUsageCap(workspaceID: $0.workspaceID, input, tokens: $0.tokens)
            }
            return
        }
        let patch = UsageCapPatch(
            maxTokens: count.map { $0.value.map { .set($0) } ?? .clear },
            maxCostMicros: micros.map { $0.value.map { .set($0) } ?? .clear },
            enabled: isOn == shown.enabled ? nil : isOn)
        guard !patch.isEmpty else {
            isDone = true
            return
        }
        await change(shown) { context, id in
            _ = try await context.relay.updateUsageCap(
                workspaceID: context.workspaceID, policyID: id, patch, tokens: context.tokens)
        }
    }

    /// Removes the cap. Ask the person first.
    public func delete() async {
        guard canSend, let shown = cap else { return }
        await change(shown) { context, id in
            try await context.relay.deleteUsageCap(workspaceID: context.workspaceID, policyID: id, tokens: context.tokens)
        }
    }

    /// Reads the cap again and sends only when it has not moved.
    private func change(
        _ shown: UsageCapPolicy, _ send: @escaping @Sendable (WorkspaceContext, String) async throws -> Void
    ) async {
        isSending = true
        problem = nil
        let live: UsageCapPolicy
        do {
            guard let caps = try await context.whileCurrent({
                try await $0.relay.usageCaps(workspaceID: $0.workspaceID, tokens: $0.tokens)
            }) else { return isSending = false }
            guard let found = caps.policies.first(where: { $0.id == shown.id }) else {
                await reread()
                problem = .gone
                return isSending = false
            }
            live = found
        } catch {
            // Nothing was sent.
            problem = LoadFailure(error).kind == .denied ? .forbidden : .stale
            return isSending = false
        }
        guard live.updatedAt == shown.updatedAt, !live.followsAgentBudget else {
            // Show what it says now; the person decides again.
            cap = live
            take(live)
            await reread()
            problem = live.followsAgentBudget ? .followsAgentBudget : .stale
            return isSending = false
        }
        await write { try await send($0, shown.id) }
    }

    private func write(_ send: @escaping @Sendable (WorkspaceContext) async throws -> Void) async {
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            guard try await context.whileCurrent(send) != nil else { return }
            await reread()
            isDone = true
        } catch {
            let problem = problem(of: error)
            await reread()
            self.problem = problem
        }
    }

    private func problem(of error: Error) -> Problem {
        if error is AuthError { return .signInAgain }
        let failure = LoadFailure(error)
        switch failure.code {
        case "conflict": return .followsAgentBudget
        case "not_found": return .gone
        case "forbidden": return .forbidden
        case "scope_required": return .signInAgain
        case "client_unavailable": return .unavailable
        case "rate_limited": return .rateLimited
        default: break
        }
        if (error as? RelayFailure)?.relayError.writeCertainlyRefused == true { return .refused }
        return isNew ? .createUnknown : .unknown
    }

    private func take(_ cap: UsageCapPolicy) {
        cost = shownCost(cap)
        tokens = shownTokens(cap)
        isOn = cap.enabled
    }

    private func shownCost(_ cap: UsageCapPolicy?) -> String {
        guard let micros = cap?.maxCostMicros.flatMap({ Int64(exactly: $0) }) else { return "" }
        var text = String(micros / 1_000_000)
        var fraction = String(String(1_000_000 + micros % 1_000_000).dropFirst())
        while fraction.hasSuffix("0") { fraction.removeLast() }
        if !fraction.isEmpty { text += separator + fraction }
        return text
    }

    private func shownTokens(_ cap: UsageCapPolicy?) -> String {
        cap?.maxTokens.flatMap { Int64(exactly: $0) }.map(String.init) ?? ""
    }

    struct Typed: Equatable {
        let value: Int64?
    }

    /// A typed limit in the smallest unit, read digit by digit so no amount is lost to rounding.
    /// `value` is nil for an empty field; the whole answer is nil for a text that is no amount above
    /// zero. Only the person's own decimal separator is read, so a grouping mark is refused rather than
    /// taken for a much smaller number.
    static func limit(_ text: String, places: Int, separator: String) -> Typed? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return Typed(value: nil) }
        let parts = places > 0 ? text.components(separatedBy: separator) : [text]
        let whole = parts[0]
        let fraction = parts.count > 1 ? parts[1] : ""
        let digits = whole + fraction
        guard parts.count <= 2, !digits.isEmpty, fraction.count <= places,
              digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
              let number = Int64(digits + String(repeating: "0", count: places - fraction.count)),
              // The server counts in whole numbers a browser can hold exactly.
              number > 0, number <= 9_007_199_254_740_991 else { return nil }
        return Typed(value: number)
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
