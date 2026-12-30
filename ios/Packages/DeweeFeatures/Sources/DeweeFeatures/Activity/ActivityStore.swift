import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The workspace's activity log, newest first, a page at a time.
@MainActor
@Observable
public final class ActivityStore: WorkspaceStore {
    public static let pageSize = 30

    public private(set) var phase: LoadPhase = .loading
    public private(set) var rows: [ActivityRow] = []
    public private(set) var outcome: ActivityOutcome?
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    /// Some sources or rows could not be read, so the list is not complete.
    public private(set) var isIncomplete = false
    public private(set) var staleFailure: LoadFailure?

    private let context: WorkspaceContext
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var generation = 0

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    public func close() {
        generation += 1
        clear()
        staleFailure = nil
        phase = .loading
    }

    /// Shows only actions that ended this way, or all of them.
    public func show(_ outcome: ActivityOutcome?) async {
        guard outcome != self.outcome else { return }
        self.outcome = outcome
        clear()
        phase = .loading
        await refresh()
    }

    public func refresh() async {
        generation += 1
        let generation = generation
        isLoadingMore = false
        do {
            guard let page = try await page(after: nil), generation == self.generation else { return }
            rows = page.rows.items
            isIncomplete = page.unavailableSourceCount > 0 || page.rows.unreadableCount > 0
            cursor = page.nextCursor
            hasMore = cursor != nil
            staleFailure = nil
            phase = .loaded
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            fail(LoadFailure(error))
        }
    }

    public func loadMore() async {
        guard let cursor, !isLoadingMore else { return }
        let generation = generation
        isLoadingMore = true
        do {
            let page = try await page(after: cursor)
            guard generation == self.generation else { return }
            isLoadingMore = false
            guard let page else { return }
            rows += page.rows.items
            isIncomplete = isIncomplete || page.unavailableSourceCount > 0 || page.rows.unreadableCount > 0
            self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
            hasMore = self.cursor != nil
            staleFailure = nil
        } catch {
            guard generation == self.generation else { return }
            isLoadingMore = false
            if !Task.isCancelled { fail(LoadFailure(error)) }
        }
    }

    private func page(after cursor: String?) async throws -> ActivityPage? {
        let outcome = outcome
        return try await context.whileCurrent {
            try await $0.relay.activity(
                workspaceID: $0.workspaceID, from: nil, to: nil, outcome: outcome, actor: nil, action: nil,
                cursor: cursor, limit: Self.pageSize, tokens: $0.tokens)
        }
    }

    private func fail(_ failure: LoadFailure) {
        if phase == .loaded, !failure.endsAccess {
            staleFailure = failure
        } else {
            clear()
            phase = .failed(failure)
        }
    }

    private func clear() {
        rows = []
        cursor = nil
        hasMore = false
        isIncomplete = false
        isLoadingMore = false
    }
}
