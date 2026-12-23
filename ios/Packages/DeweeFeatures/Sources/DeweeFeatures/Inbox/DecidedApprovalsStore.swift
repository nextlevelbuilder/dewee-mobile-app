import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// What became of the approvals this person's own work asked for, newest first.
@MainActor
@Observable
public final class DecidedApprovalsStore: WorkspaceStore {
    public private(set) var phase: LoadPhase = .loading
    public private(set) var approvals: [Approval] = []
    /// The last read failed as a whole or in part, so the list may be missing or out of date.
    public private(set) var staleFailure: LoadFailure?
    /// There are older ones, or some this app cannot show.
    public private(set) var hasUnlisted = false

    private let context: WorkspaceContext
    @ObservationIgnored private var generation = 0

    static let pageSize = 20
    private nonisolated static let statuses: [ApprovalStatus] = [.approved, .denied, .expired]

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    public func refresh() async {
        generation += 1
        let generation = generation
        let answers = await withTaskGroup(of: (ApprovalStatus, Result<ApprovalList, LoadFailure>?).self) { group in
            for status in Self.statuses {
                group.addTask { [context] in (status, await Self.read(status, in: context)) }
            }
            var answers: [ApprovalStatus: Result<ApprovalList, LoadFailure>] = [:]
            for await (status, answer) in group { answers[status] = answer }
            return answers
        }
        guard generation == self.generation, !Task.isCancelled, answers.count == Self.statuses.count else { return }

        var rows: [Approval] = []
        var failures: [LoadFailure] = []
        var unlisted = false
        for status in Self.statuses {
            switch answers[status] {
            case .success(let list):
                rows += list.approvals.items.filter { $0.status == status }
                unlisted = unlisted || list.total > list.approvals.items.count || list.approvals.unreadableCount > 0
            case .failure(let failure):
                failures.append(failure)
                rows += approvals.filter { $0.status == status }
            case nil:
                return
            }
        }
        if let ended = failures.first(where: \.endsAccess) {
            approvals = []
            staleFailure = nil
            phase = .failed(ended)
            return
        }
        if failures.count == Self.statuses.count, phase != .loaded, let failure = failures.first {
            phase = .failed(failure)
            return
        }
        approvals = rows.sorted {
            let (left, right) = ($0.settledAt ?? .distantPast, $1.settledAt ?? .distantPast)
            return left == right ? $0.id < $1.id : left > right
        }
        hasUnlisted = unlisted
        staleFailure = failures.first
        phase = .loaded
    }

    public func close() {
        generation += 1
        approvals = []
        staleFailure = nil
        hasUnlisted = false
        phase = .loading
    }

    private nonisolated static func read(
        _ status: ApprovalStatus, in context: WorkspaceContext
    ) async -> Result<ApprovalList, LoadFailure>? {
        do {
            return try await context.whileCurrent {
                try await $0.relay.approvals(
                    workspaceID: $0.workspaceID, scope: .mine, status: status, limit: pageSize, offset: nil,
                    tokens: $0.tokens)
            }.map { .success($0) }
        } catch {
            return .failure(LoadFailure(error))
        }
    }
}

extension Approval {
    /// When it was decided or ran out.
    public var settledAt: Date? {
        resolvedAt.date ?? (status == .expired || expired ? expiresAt.date : nil) ?? updatedAt.date
    }
}
