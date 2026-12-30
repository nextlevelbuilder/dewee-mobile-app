import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Whether group and direct messages are offered in a workspace, and whether agents can take part.
extension WorkspaceContext {
    public var hasRooms: Bool { capabilities.state(of: .collab).isUsable }
    public var hasRoomAgents: Bool { capabilities.state(of: .collab, child: "agent_adapter").isUsable }
}

extension LoadFailure {
    /// The room, or rooms altogether, may not be read any more, so nothing of them is kept.
    var endsRoomAccess: Bool { endsAccess || kind == .unsupported }
}

/// The person's group and direct messages in one workspace, and each room opened from them.
///
/// Everything is held in memory only and is gone when the workspace closes.
@MainActor
@Observable
public final class RoomsStore: WorkspaceStore {
    /// What became of making a room or opening a direct message.
    public enum Creation: Equatable, Sendable {
        /// - Parameter isPartial: the group exists, but not every invitation was confirmed.
        case opened(roomID: String, isPartial: Bool)
        case failed(LoadFailure)
        /// Nobody knows whether it was made. It is not sent again; the list says.
        case unknown(requestID: String?)
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var rooms: [Room] = []
    public private(set) var directory: RoomDirectory?
    public private(set) var hasMore = false
    public private(set) var isLoadingMore = false
    public private(set) var hasUnreadable = false
    public private(set) var staleFailure: LoadFailure?
    public private(set) var isCreating = false

    public private(set) var context: WorkspaceContext
    @ObservationIgnored private var conversations: [String: RoomConversation] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pageCount = 1
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var isClosed = false

    /// Pages kept up to date by a refresh.
    private static let mostPages = 10

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    /// The room's state, made on first use and kept until the workspace closes.
    public func conversation(_ roomID: String) -> RoomConversation {
        // A room that was left stays only while its screen closes. Opening it again, after being added
        // back, starts over.
        if let existing = conversations[roomID], !existing.hasLeft || existing.isOnScreen { return existing }
        let made = RoomConversation(roomID: roomID, store: self)
        if isClosed { made.close() } else { conversations[roomID] = made }
        return made
    }

    /// The name a room is listed under: its own, or the other person's.
    public func title(of room: Room) -> String? {
        let name = room.kind == .dm ? directory?.name(of: room.peerUserID) : room.name
        let line = name?.plainLine
        return line?.isEmpty == false ? line : nil
    }

    /// Reads the people and the loaded pages of rooms again, keeping what is shown.
    public func refresh() async { await read(withDirectory: true) }

    public func refreshList() async { await read(withDirectory: directory == nil) }

    private func read(withDirectory: Bool) async {
        guard !isClosed, context.hasRooms else { return }
        generation += 1
        let generation = generation
        isLoadingMore = false
        let pages = pageCount
        do {
            let answer = try await context.whileCurrent { context -> (RoomDirectory?, [Room], String?, Bool) in
                let people: RoomDirectory? = withDirectory
                    ? try await context.relay.room(.directory, workspaceID: context.workspaceID, tokens: context.tokens)
                    : nil
                var rooms: [Room] = []
                var next: String?
                var unreadable = false
                for _ in 0..<pages {
                    let page = try await context.relay.room(
                        .list(cursor: next), workspaceID: context.workspaceID, tokens: context.tokens)
                    rooms += page.rooms.items
                    unreadable = unreadable || page.rooms.unreadableCount > 0
                    next = page.nextCursor == next ? nil : page.nextCursor
                    if next == nil { break }
                }
                return (people, rooms, next, unreadable)
            }
            guard generation == self.generation, let (people, rooms, next, unreadable) = answer else { return }
            if let people { directory = people }
            self.rooms = Self.listed(rooms)
            cursor = next
            hasMore = next != nil
            hasUnreadable = unreadable
            staleFailure = nil
            phase = .loaded
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            fail(LoadFailure(error))
        }
    }

    public func loadMore() async {
        guard phase == .loaded, let cursor, !isLoadingMore else { return }
        isLoadingMore = true
        let generation = generation
        do {
            let page = try await context.whileCurrent {
                try await $0.relay.room(.list(cursor: cursor), workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard generation == self.generation, let page else { return }
            rooms = Self.listed(rooms + page.rooms.items)
            self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
            hasMore = self.cursor != nil
            hasUnreadable = hasUnreadable || page.rooms.unreadableCount > 0
            pageCount = min(pageCount + 1, Self.mostPages)
            isLoadingMore = false
        } catch {
            guard generation == self.generation else { return }
            isLoadingMore = false
            if !Task.isCancelled { fail(LoadFailure(error)) }
        }
    }

    private static func listed(_ rooms: [Room]) -> [Room] {
        var seen: Set<String> = []
        return rooms.filter { $0.kind != .unknown && seen.insert($0.id).inserted }
    }

    private func fail(_ failure: LoadFailure) {
        if failure.endsRoomAccess {
            purge()
            // Open rooms stay the same objects, so their screens say why and ask nothing by themselves.
            conversations.values.forEach { $0.lose(failure) }
            phase = .failed(failure)
        } else if phase == .loaded {
            staleFailure = failure
        } else {
            phase = .failed(failure)
        }
    }

    private func purge() {
        rooms = []
        directory = nil
        cursor = nil
        hasMore = false
        isLoadingMore = false
        hasUnreadable = false
        staleFailure = nil
        pageCount = 1
    }

    /// The person may not read this room any more, or left it.
    func forget(_ roomID: String) {
        rooms.removeAll { $0.id == roomID }
    }

    /// Takes over what an open room knows of itself, so the list is not behind it.
    func update(_ room: Room) {
        if let index = rooms.firstIndex(where: { $0.id == room.id }) { rooms[index] = room }
    }

    /// Open rooms and what is being written in them stay when something else about the workspace
    /// changes.
    public func adopt(_ next: WorkspaceContext) -> Bool {
        guard next.userID == context.userID, next.hasRooms == context.hasRooms,
              next.hasRoomAgents == context.hasRoomAgents else { return false }
        // Taken over: the consent question names the AI processor from here.
        context = next
        return true
    }

    public func close() {
        isClosed = true
        generation += 1
        purge()
        conversations.values.forEach { $0.close() }
        conversations = [:]
        phase = .loading
    }

    // MARK: New conversations

    public func createGroup(name: String, people: [String], agents: [String]) async -> Creation? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.unicodeScalars.count <= 160 else { return nil }
        guard context.hasRoomAgents || agents.isEmpty else { return nil }
        return await create {
            let made = try await $0.relay.room(.create(name: name), workspaceID: $0.workspaceID, tokens: $0.tokens)
            guard made.room.kind == .room else { throw RelayError.decoding(requestID: "") }
            var isPartial = false
            do {
                try await Self.invite(people: people, agents: agents, to: made.room.id, role: .member, $0)
            } catch {
                isPartial = true
            }
            return (made.room.id, isPartial)
        }
    }

    public func openDirectMessage(with userID: String) async -> Creation? {
        await create {
            let made = try await $0.relay.room(
                .directMessage(userID: userID), workspaceID: $0.workspaceID, tokens: $0.tokens)
            guard made.room.kind == .dm else { throw RelayError.decoding(requestID: "") }
            return (made.room.id, false)
        }
    }

    private func create(
        _ work: @Sendable (WorkspaceContext) async throws -> (String, Bool)
    ) async -> Creation? {
        guard !isCreating, !isClosed else { return nil }
        isCreating = true
        defer { isCreating = false }
        do {
            guard let (roomID, isPartial) = try await context.whileCurrent(work) else { return nil }
            await refreshList()
            return .opened(roomID: roomID, isPartial: isPartial)
        } catch {
            let result = DecisionResult(writeFailure: error)
            if result.outcome == .unknown { return .unknown(requestID: result.requestID) }
            return .failed(LoadFailure(error))
        }
    }

    /// One person or agent after another. A batch stops at the first refusal, and never continues in
    /// a workspace that was closed: the token source refuses there.
    nonisolated static func invite(
        people: [String], agents: [String], to roomID: String, role: RoomRole, _ context: WorkspaceContext
    ) async throws {
        for userID in people {
            _ = try await context.relay.room(
                .addMember(roomID: roomID, userID: userID, role: role),
                workspaceID: context.workspaceID, tokens: context.tokens)
        }
        for agentKey in agents {
            _ = try await context.relay.room(
                .addAgent(roomID: roomID, agentKey: agentKey), workspaceID: context.workspaceID, tokens: context.tokens)
        }
    }
}
