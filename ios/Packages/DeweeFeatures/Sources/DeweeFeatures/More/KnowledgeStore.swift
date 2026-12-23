import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The documents the person may read in Knowledge: a list by who it is for, and a search.
@MainActor
@Observable
public final class KnowledgeStore: WorkspaceStore {
    public enum SearchState: Equatable, Sendable {
        /// Nothing is searched; the list shows.
        case idle
        case tooLong
        case searching
        case found([KnowledgeDocument], hasUnreadable: Bool)
        case failed(LoadFailure)
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var documents: [KnowledgeDocument] = []
    public private(set) var filter: KnowledgeFilter?
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    public private(set) var hasUnreadable = false
    public private(set) var staleFailure: LoadFailure?
    public private(set) var search: SearchState = .idle

    public static let longestQuery = 500
    static let searchLimit = 50
    static let pageSize = 50

    private let context: WorkspaceContext
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var query = ""

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    /// The best matches only: there may be more than the server returns at once.
    public var mayHaveMoreMatches: Bool {
        guard case .found(let documents, _) = search else { return false }
        return documents.count >= Self.searchLimit
    }

    public func refresh() async {
        generation += 1
        isLoadingMore = false
        await read(cursor: nil, generation)
    }

    public func show(_ filter: KnowledgeFilter?) async {
        guard filter != self.filter else { return }
        self.filter = filter
        generation += 1
        clear()
        phase = .loading
        await read(cursor: nil, generation)
    }

    public func loadMore() async {
        guard phase == .loaded, let cursor, !isLoadingMore else { return }
        isLoadingMore = true
        let generation = generation
        await read(cursor: cursor, generation)
        if generation == self.generation { isLoadingMore = false }
    }

    public func close() {
        generation += 1
        searchGeneration += 1
        clear()
        search = .idle
        query = ""
        phase = .loading
    }

    private func clear() {
        documents = []
        cursor = nil
        hasMore = false
        isLoadingMore = false
        hasUnreadable = false
        staleFailure = nil
    }

    private func read(cursor: String?, _ generation: Int) async {
        let filter = filter
        do {
            let page = try await context.whileCurrent {
                try await $0.relay.knowledgeDocuments(
                    workspaceID: $0.workspaceID, filter: filter, limit: Self.pageSize, cursor: cursor, tokens: $0.tokens)
            }
            guard generation == self.generation, let page else { return }
            let earlier = cursor == nil ? [] : documents
            let known = Set(earlier.map(\.id))
            documents = earlier + page.documents.items.filter { !known.contains($0.id) }
            // The same cursor again would read the same page for ever.
            self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
            hasMore = self.cursor != nil
            hasUnreadable = page.documents.unreadableCount > 0 || (cursor != nil && hasUnreadable)
            staleFailure = nil
            phase = .loaded
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                clear()
                phase = .failed(failure)
            }
        }
    }

    /// Searches every document the person may read. A later query replaces an earlier one, whose
    /// answer is dropped however late it comes.
    public func find(_ text: String) async {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        searchGeneration += 1
        let generation = searchGeneration
        guard !query.isEmpty else { return search = .idle }
        guard query.unicodeScalars.count <= Self.longestQuery else { return search = .tooLong }
        search = .searching
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.searchKnowledge(
                    workspaceID: $0.workspaceID, query: query, limit: Self.searchLimit, tokens: $0.tokens)
            }
            guard generation == searchGeneration, let answer else { return }
            var seen: Set<String> = []
            search = .found(
                answer.results.items.map(\.document).filter { seen.insert($0.id).inserted },
                hasUnreadable: answer.results.unreadableCount > 0)
        } catch {
            guard generation == searchGeneration, !Task.isCancelled else { return }
            search = .failed(LoadFailure(error))
        }
    }

    public func findAgain() async { await find(query) }
}
