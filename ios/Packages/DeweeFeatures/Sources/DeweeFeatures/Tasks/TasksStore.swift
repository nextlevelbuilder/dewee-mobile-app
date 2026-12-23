import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The person's own tasks, newest first as the server orders them, one page at a time.
@MainActor
@Observable
public final class TasksStore: WorkspaceStore {
    public private(set) var phase: LoadPhase = .loading
    public private(set) var tasks: [WorkTask] = []
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    /// The last read failed, so the list may be out of date or shorter than it could be.
    public private(set) var staleFailure: LoadFailure?
    /// The server sent a task this app cannot show.
    public private(set) var hasUnreadable = false

    private let context: WorkspaceContext
    /// Rows of the pages read so far, unreadable ones included: where the next page starts.
    @ObservationIgnored private var nextOffset = 0
    @ObservationIgnored private var generation = 0

    static let pageSize = 50

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    /// Reads the first page again. Later pages are read anew when asked for.
    public func refresh() async {
        generation += 1
        isLoadingMore = false
        await read(offset: 0, generation)
    }

    public func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        let generation = generation
        await read(offset: nextOffset, generation)
        if generation == self.generation { isLoadingMore = false }
    }

    public func close() {
        generation += 1
        tasks = []
        hasMore = false
        isLoadingMore = false
        staleFailure = nil
        hasUnreadable = false
        phase = .loading
    }

    private func read(offset: Int, _ generation: Int) async {
        do {
            let page = try await context.whileCurrent {
                try await $0.relay.tasks(
                    workspaceID: $0.workspaceID, mineOnly: true, status: nil, limit: Self.pageSize,
                    offset: offset == 0 ? nil : offset, tokens: $0.tokens)
            }
            guard generation == self.generation, let page else { return }
            // Tasks added meanwhile push rows onto the next page, so a row can come twice.
            var rows = offset == 0 ? [] : tasks
            let known = Set(rows.map(\.id))
            rows += page.tasks.items.filter { !known.contains($0.id) }
            tasks = rows
            nextOffset = offset + page.tasks.items.count + page.tasks.unreadableCount
            hasMore = page.hasMore && nextOffset > offset
            hasUnreadable = page.tasks.unreadableCount > 0 || (offset > 0 && hasUnreadable)
            staleFailure = nil
            phase = .loaded
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                tasks = []
                hasMore = false
                phase = .failed(failure)
            }
        }
    }
}

extension LiveRead where Value == WorkTask {
    /// One task, for a screen that was asked to open it.
    public static func task(_ id: String, in context: WorkspaceContext) -> LiveRead<WorkTask> {
        LiveRead(context) {
            try await $0.relay.task(workspaceID: $0.workspaceID, taskID: id, tokens: $0.tokens)
        }
    }
}

extension LiveRead where Value == RunView {
    /// The steps of one run. A long run can have more steps than one read returns; `RunView` then
    /// does not claim to know how it ended.
    public static func run(_ id: String, in context: WorkspaceContext) -> LiveRead<RunView> {
        LiveRead(context) {
            RunView(try await $0.relay.runTimeline(
                workspaceID: $0.workspaceID, runID: id, limit: nil, offset: nil, tokens: $0.tokens))
        }
    }
}
