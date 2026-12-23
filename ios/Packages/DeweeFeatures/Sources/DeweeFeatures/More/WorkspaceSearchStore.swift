import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One search over everything the person may read in the workspace, a section for each kind.
@MainActor
@Observable
public final class WorkspaceSearchStore: WorkspaceStore {
    public enum Phase: Equatable, Sendable {
        case idle
        case tooShort, tooLong
        case searching
        case found
        case failed(LoadFailure)
    }

    /// One kind of result. Each keeps its own state: one that failed never hides the others.
    public struct Section: Equatable, Identifiable, Sendable {
        public let scope: SearchScope
        public let status: SearchSectionStatus
        public let total: Int
        public let totalCapped: Bool
        public internal(set) var results: [SearchResult]
        public internal(set) var nextCursor: String?
        public internal(set) var isLoadingMore = false
        public internal(set) var moreFailure: LoadFailure?

        public var id: SearchScope { scope }
    }

    public private(set) var phase: Phase = .idle
    public private(set) var sections: [Section] = []
    /// The results could not be read again and may be out of date.
    public private(set) var staleFailure: LoadFailure?

    static let pageSize = 20

    private let context: WorkspaceContext
    @ObservationIgnored private var query = ""
    @ObservationIgnored private var generation = 0

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    /// Nothing matched anywhere, and every section that may be searched did answer in full.
    public var foundNothing: Bool {
        phase == .found && sections.allSatisfy { $0.results.isEmpty && ($0.status == .ok || $0.status == .forbidden || $0.status == .off) }
            && sections.contains { $0.status == .ok }
    }

    public func find(_ text: String) async {
        let trimmed = text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == query, phase == .found { return }
        await run(trimmed)
    }

    /// Asks again for what is shown, after a failure or when the app comes back.
    public func refresh() async {
        guard !query.isEmpty, phase != .searching else { return }
        await run(query)
    }

    public func close() {
        generation += 1
        query = ""
        stop(.idle)
    }

    private func run(_ text: String) async {
        generation += 1
        let generation = generation
        let isSameQuery = text == query
        query = text
        let length = text.unicodeScalars.count
        guard length > 0 else { return stop(.idle) }
        guard length >= WorkspaceSearchRequest.queryLength.lowerBound else { return stop(.tooShort) }
        guard let request = WorkspaceSearchRequest(query: text, scopes: SearchScope.searchable, limit: Self.pageSize) else {
            return stop(.tooLong)
        }
        if !isSameQuery || sections.isEmpty { stop(.searching) }
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.search(workspaceID: $0.workspaceID, request, tokens: $0.tokens)
            }
            guard generation == self.generation, let answer else { return }
            sections = SearchScope.searchable.compactMap(answer.section).map(Self.section)
            staleFailure = nil
            phase = .found
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if phase == .found, !failure.endsAccess {
                staleFailure = failure
            } else {
                stop(.failed(failure))
            }
        }
    }

    private func stop(_ phase: Phase) {
        sections = []
        staleFailure = nil
        self.phase = phase
    }

    private static func section(_ answer: SearchSection) -> Section {
        var seen: Set<String> = []
        return Section(
            scope: answer.scope, status: answer.status, total: answer.total, totalCapped: answer.totalCapped,
            results: answer.results.filter { seen.insert($0.id).inserted }, nextCursor: answer.nextCursor)
    }

    public func loadMore(_ scope: SearchScope) async {
        guard let index = sections.firstIndex(where: { $0.scope == scope }), !sections[index].isLoadingMore,
              let cursor = sections[index].nextCursor,
              let request = WorkspaceSearchRequest(query: query, scopes: [scope], limit: Self.pageSize, cursor: cursor)
        else { return }
        let generation = generation
        sections[index].isLoadingMore = true
        sections[index].moreFailure = nil
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.search(workspaceID: $0.workspaceID, request, tokens: $0.tokens)
            }
            guard generation == self.generation, let answer else { return }
            guard let page = answer.section(scope), page.status.hasResults else {
                sections[index].isLoadingMore = false
                sections[index].moreFailure = LoadFailure(kind: .unavailable)
                return
            }
            let known = Set(sections[index].results.map(\.id))
            sections[index].results += page.results.filter { !known.contains($0.id) }
            sections[index].nextCursor = page.nextCursor == cursor ? nil : page.nextCursor
            sections[index].isLoadingMore = false
        } catch {
            guard generation == self.generation else { return }
            sections[index].isLoadingMore = false
            if !Task.isCancelled { sections[index].moreFailure = LoadFailure(error) }
        }
    }
}

/// Where a result leads inside the app.
public enum SearchDestination: Equatable, Hashable, Sendable {
    case document(id: String)
    case teamTask(team: String, id: String)
    case route(AppRoute)
}

extension SearchResult {
    /// Nil when this app has no screen for the result; it is then shown without a link.
    public var destination: SearchDestination? {
        switch kind {
        case "knowledge_document": return .document(id: id)
        case "task": return .route(.task(id: id))
        case "team_task": return open["team_id"].flatMap { $0.isEmpty ? nil : .teamTask(team: $0, id: id) }
        case "agent": return open["agent_key"].flatMap { $0.isEmpty ? nil : .route(.agent(key: $0)) }
        default: return nil
        }
    }
}
