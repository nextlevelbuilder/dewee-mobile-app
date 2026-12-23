import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One request in the Inbox.
public enum InboxItem: Equatable, Identifiable, Sendable {
    case approval(Approval)
    case interaction(InteractionCase)

    public var id: String {
        switch self {
        case .approval(let approval): return "approval:\(approval.id)"
        case .interaction(let interaction): return "interaction:\(interaction.id)"
        }
    }

    public var deadline: Date? {
        switch self {
        case .approval(let approval): return approval.expiresAt.date
        case .interaction(let interaction): return interaction.deadline.date
        }
    }

    public var createdAt: Date? {
        switch self {
        case .approval(let approval): return approval.createdAt.date
        case .interaction(let interaction): return interaction.createdAt.date
        }
    }

    /// Still waiting for an answer from someone at `now`.
    public func isWaiting(at now: Date) -> Bool {
        if let deadline, deadline <= now { return false }
        switch self {
        case .approval(let approval): return approval.status == .pending && !approval.expired
        case .interaction(let interaction): return interaction.state == .pending
        }
    }

    /// Waiting for this person: they can answer it here, or where the question was asked.
    public func needsMe(at now: Date) -> Bool {
        guard isWaiting(at: now) else { return false }
        switch self {
        case .approval(let approval): return approval.actionability(at: now).mayDeny
        case .interaction(let interaction):
            return interaction.canDecide
                && (interaction.needsChoiceElsewhere || !interaction.decisions(at: now).isEmpty)
        }
    }
}

/// What waits for an answer: command approvals and the questions agents asked, soonest deadline first.
@MainActor
@Observable
public final class InboxStore: WorkspaceStore {
    public private(set) var phase: LoadPhase = .loading
    /// The last read failed as a whole or in part, so the list may be missing or out of date.
    public private(set) var staleFailure: LoadFailure?
    /// The server has more than was read, or sent something this app cannot show.
    public private(set) var hasUnlisted = false

    private var approvals: [Approval] = []
    private var interactions: [InteractionCase] = []
    /// Requests known to be settled or gone. A list read that began before the answer may still hold
    /// them; none of them ever waits again.
    private var settled: Set<String> = []
    private let context: WorkspaceContext
    private let clock: @Sendable () -> Date
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var approvalReviews: [String: ApprovalReview] = [:]
    @ObservationIgnored private var interactionReviews: [String: InteractionReview] = [:]

    static let pageSize = 100

    public init(_ context: WorkspaceContext, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.context = context
        self.clock = clock
    }

    /// Whether this person decides approvals. Everyone else sees only their own and waits for them.
    public var mayDecideApprovals: Bool { context.mayDecideForWorkspace }

    /// Waiting on this person at `now`. Its count is the badge of the Inbox tab.
    public func needsMe(at now: Date = Date()) -> [InboxItem] {
        items.filter { isForMe($0, at: now) }
    }

    /// Still open, but someone else answers.
    public func waitingOnOthers(at now: Date = Date()) -> [InboxItem] {
        items.filter { $0.isWaiting(at: now) && !isForMe($0, at: now) }
    }

    /// What needs this person after they are done with `id`.
    public func next(after id: String, at now: Date = Date()) -> InboxItem? {
        needsMe(at: now).first { $0.id != id }
    }

    /// The review of one approval. The same one comes back until the workspace closes, so an answer on
    /// its way and an unknown outcome survive leaving the screen.
    public func review(approval id: String) -> ApprovalReview {
        if let review = approvalReviews[id] { return review }
        let review = ApprovalReview(
            context, rules: .approval(id), clock: clock,
            onLive: { [weak self] in self?.took($0) },
            onGone: { [weak self] in self?.settled.insert("approval:\(id)") })
        approvalReviews[id] = review
        return review
    }

    public func review(interaction id: String) -> InteractionReview {
        if let review = interactionReviews[id] { return review }
        let review = InteractionReview(
            context, rules: .interaction(id), clock: clock,
            onLive: { [weak self] in self?.took($0.summary) },
            onGone: { [weak self] in self?.settled.insert("interaction:\(id)") })
        interactionReviews[id] = review
        return review
    }

    private func isForMe(_ item: InboxItem, at now: Date) -> Bool {
        if case .approval = item, !mayDecideApprovals { return false }
        return item.needsMe(at: now)
    }

    private func took(_ live: Approval) {
        if live.status != .pending || live.expired { settled.insert("approval:\(live.id)") }
        if let index = approvals.firstIndex(where: { $0.id == live.id }) { approvals[index] = live }
    }

    private func took(_ live: InteractionCase) {
        if live.state != .pending { settled.insert("interaction:\(live.id)") }
        if let index = interactions.firstIndex(where: { $0.id == live.id }) { interactions[index] = live }
    }

    /// Whether an empty list means that nothing waits.
    public var isComplete: Bool { phase == .loaded && staleFailure == nil && !hasUnlisted }

    private var items: [InboxItem] {
        (approvals.map(InboxItem.approval) + interactions.map(InboxItem.interaction)).filter {
            !settled.contains($0.id)
        }.sorted { left, right in
            let (first, second) = (left.deadline ?? .distantFuture, right.deadline ?? .distantFuture)
            if first != second { return first < second }
            let (older, newer) = (left.createdAt ?? .distantFuture, right.createdAt ?? .distantFuture)
            return older == newer ? left.id < right.id : older < newer
        }
    }

    public func refresh() async {
        generation += 1
        let generation = generation
        async let approvalRead = readApprovals()
        async let interactionRead = readInteractions()
        let (approvalAnswer, interactionAnswer) = await (approvalRead, interactionRead)
        // A cancelled read (the screen went away mid-refresh) failed for no reason worth showing.
        guard generation == self.generation, !Task.isCancelled else { return }
        guard let approvalAnswer, let interactionAnswer else { return }

        var failures: [LoadFailure] = []
        var unlisted = false
        switch approvalAnswer {
        case .success(let list):
            approvals = list.approvals.items
            unlisted = list.approvals.unreadableCount > 0 || list.total > list.approvals.items.count
        case .failure(let failure):
            if failure.endsAccess { approvals = [] }
            failures.append(failure)
        }
        switch interactionAnswer {
        case .success(let list):
            // A question that mirrors a command approval is already in the list as that approval.
            interactions = list.cases.items.filter { !$0.mirrorsApproval }
            unlisted = unlisted || list.cases.unreadableCount > 0 || list.truncated || list.nextCursor != nil
        case .failure(let failure) where failures.isEmpty && [.notFound, .unsupported].contains(failure.kind):
            // A server without questions in the Inbox. The approvals show that the workspace is there.
            interactions = []
        case .failure(let failure):
            if failure.endsAccess { interactions = [] }
            failures.append(failure)
        }
        hasUnlisted = unlisted
        if failures.count == 2, let failure = failures.first(where: \.endsAccess) ?? failures.first,
           phase != .loaded || failure.endsAccess {
            staleFailure = nil
            phase = .failed(failure)
        } else {
            staleFailure = failures.first
            phase = .loaded
        }
    }

    public func close() {
        generation += 1
        approvalReviews.values.forEach { $0.close() }
        interactionReviews.values.forEach { $0.close() }
        approvalReviews = [:]
        interactionReviews = [:]
        settled = []
        approvals = []
        interactions = []
        staleFailure = nil
        hasUnlisted = false
        phase = .loading
    }

    private func readApprovals() async -> Result<ApprovalList, LoadFailure>? {
        await answer {
            try await $0.relay.approvals(
                workspaceID: $0.workspaceID, scope: $0.approvalScope, status: .pending, limit: Self.pageSize, offset: nil,
                tokens: $0.tokens)
        }
    }

    private func readInteractions() async -> Result<InteractionCaseList, LoadFailure>? {
        await answer {
            try await $0.relay.interactions(
                workspaceID: $0.workspaceID, state: .pending, kind: nil, limit: Self.pageSize, cursor: nil,
                tokens: $0.tokens)
        }
    }

    /// Nil when the workspace closed meanwhile.
    private func answer<Value: Sendable>(
        _ read: @Sendable (WorkspaceContext) async throws -> Value
    ) async -> Result<Value, LoadFailure>? {
        do {
            return try await context.whileCurrent(read).map { .success($0) }
        } catch {
            return .failure(LoadFailure(error))
        }
    }
}
