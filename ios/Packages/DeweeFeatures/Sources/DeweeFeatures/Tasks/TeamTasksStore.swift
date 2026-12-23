import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The tasks of one team at a time, with the review of those that wait for one.
@MainActor
@Observable
public final class TeamTasksStore: WorkspaceStore {
    /// How far the list of teams is.
    public private(set) var teamsPhase: LoadPhase = .loading
    public private(set) var teams: [Team] = []
    /// There may be more teams than were read, or some this app cannot show.
    public private(set) var hasUnlistedTeams = false
    public private(set) var teamID: String?
    public private(set) var filter: TeamTaskFilter = .inReview

    /// How far the tasks of the chosen team are.
    public private(set) var phase: LoadPhase = .loading
    public private(set) var tasks: [TeamTask] = []
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    public private(set) var hasUnreadable = false
    /// The last read failed, so what is shown may be out of date.
    public private(set) var staleFailure: LoadFailure?

    private let context: WorkspaceContext
    private let clock: @Sendable () -> Date
    @ObservationIgnored private var reviews: [String: TeamTaskReview] = [:]
    /// Rows of the pages read so far, unreadable ones included: where the next page starts.
    @ObservationIgnored private var nextOffset = 0
    @ObservationIgnored private var generation = 0

    static let pageSize = 50
    static let maxTeams = 100

    public init(_ context: WorkspaceContext, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.context = context
        self.clock = clock
    }

    /// Why team tasks are closed here, or nil when they are open.
    public var closedState: CapabilityState? { context.teamTasksClosed }

    /// Reads the teams, then the first page of the chosen one.
    public func refresh() async {
        guard closedState == nil else { return }
        generation += 1
        isLoadingMore = false
        let generation = generation
        do {
            let list = try await context.whileCurrent {
                try await $0.relay.teams(
                    workspaceID: $0.workspaceID, limit: Self.maxTeams, offset: nil, tokens: $0.tokens).teams
            }
            guard generation == self.generation, let list else { return }
            teams = list.items
            hasUnlistedTeams = list.unreadableCount > 0 || list.items.count >= Self.maxTeams
            teamsPhase = .loaded
            if !teams.contains(where: { $0.id == teamID }) {
                clearTasks()
                teamID = teams.first?.id
            }
            staleFailure = nil
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            guard teamsPhase == .loaded, !failure.endsAccess else {
                teams = []
                teamID = nil
                clearTasks()
                teamsPhase = .failed(failure)
                return
            }
            staleFailure = failure
            return
        }
        await read(offset: 0, generation)
    }

    public func choose(team id: String) async {
        guard id != teamID, teams.contains(where: { $0.id == id }) else { return }
        teamID = id
        await readAnew()
    }

    public func choose(filter: TeamTaskFilter) async {
        guard filter != self.filter else { return }
        self.filter = filter
        await readAnew()
    }

    public func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        let generation = generation
        await read(offset: nextOffset, generation)
        if generation == self.generation { isLoadingMore = false }
    }

    /// The review of one task. The same one comes back until the workspace closes.
    public func review(team: String, task id: String) -> TeamTaskReview {
        if let review = reviews[id] { return review }
        let review = TeamTaskReview(
            context, rules: .teamTask(id, team: team), clock: clock,
            onLive: { [weak self] live in
                guard let self, let index = tasks.firstIndex(where: { $0.id == live.id }) else { return }
                tasks[index] = live
            },
            onGone: { [weak self] in self?.tasks.removeAll { $0.id == id } })
        reviews[id] = review
        return review
    }

    public func close() {
        generation += 1
        reviews.values.forEach { $0.close() }
        reviews = [:]
        teams = []
        teamID = nil
        hasUnlistedTeams = false
        teamsPhase = .loading
        clearTasks()
    }

    private func clearTasks() {
        tasks = []
        hasMore = false
        isLoadingMore = false
        hasUnreadable = false
        staleFailure = nil
        phase = .loading
    }

    private func readAnew() async {
        generation += 1
        clearTasks()
        await read(offset: 0, generation)
    }

    private func read(offset: Int, _ generation: Int) async {
        guard let teamID else {
            phase = .loaded
            return
        }
        let filter = filter
        do {
            let page = try await context.whileCurrent {
                try await $0.relay.teamTasks(
                    workspaceID: $0.workspaceID, teamID: teamID, filter: filter, limit: Self.pageSize,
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
                clearTasks()
                phase = .failed(failure)
            }
        }
    }
}
