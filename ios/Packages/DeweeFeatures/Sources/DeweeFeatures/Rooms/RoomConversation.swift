import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// What is known of one open room.
public struct RoomFeed: Equatable, Sendable {
    public internal(set) var room: Room
    public internal(set) var members: [RoomMember]
    public internal(set) var agents: [RoomAgent]
    /// Oldest first.
    public internal(set) var messages: [RoomMessage]
    /// Where `sync` continues. Reading older pages never moves it.
    var cursor: String
    var olderCursor: String?
    public internal(set) var latestPublicSeq: Int
    public internal(set) var hasUnreadable: Bool

    public var hasOlder: Bool { olderCursor != nil }

    /// Later values replace earlier ones where they stood, so a removed message keeps its place.
    static func merged(_ earlier: [RoomMessage], _ later: [RoomMessage]) -> [RoomMessage] {
        guard !later.isEmpty else { return earlier }
        var result: [RoomMessage] = []
        var places: [String: Int] = [:]
        for message in earlier + later {
            if let place = places[message.id] {
                result[place] = message
            } else {
                places[message.id] = result.count
                result.append(message)
            }
        }
        return result
    }
}

/// Pages read under different access rules are never put together.
private struct PolicyChanged: Error {}

/// One room: its messages, kept in memory and read again while it is on screen, what is being
/// written, and what the person may do in it.
@MainActor
@Observable
public final class RoomConversation {
    public enum SendState: Equatable, Sendable {
        case idle
        case sending
        /// Refused; nothing was sent and the text is still there.
        case failed(LoadFailure)
        /// Nobody knows whether it arrived. The text is locked and a retry sends the same message.
        case unconfirmed
        /// The server holds a different message under this one's id. It is never sent again.
        case conflict
    }

    public enum AcceptState: Equatable, Sendable {
        case sending, accepted, failed
    }

    public let roomID: String
    public private(set) var phase: LoadPhase = .loading
    public private(set) var feed: RoomFeed?
    /// Why the last read failed while `feed` is still shown.
    public private(set) var staleFailure: LoadFailure?
    public private(set) var isLoadingOlder = false
    public private(set) var acceptStates: [String: AcceptState] = [:]
    /// A change to members, agents or history that the server did not confirm.
    public private(set) var changeFailed = false
    /// The last change was refused because the group had changed since it was read.
    public private(set) var changeWasStale = false
    public var isPartiallyInvited = false
    public private(set) var isChanging = false
    /// The person left the room; its screen closes.
    public private(set) var hasLeft = false

    public var draft = "" {
        didSet {
            if draft != oldValue, case .failed = sendState { sendState = .idle }
        }
    }
    public private(set) var replyTargetID: String?
    public private(set) var isPrivate = false
    public private(set) var recipients: Set<String> = []
    public private(set) var sendState: SendState = .idle
    /// The server asked to wait until then.
    public private(set) var sendAllowedAt: Date?

    private weak var store: RoomsStore?
    private let context: WorkspaceContext
    /// Goes up whenever what was read is thrown away, so a late answer is dropped.
    @ObservationIgnored private var generation = 0
    /// Goes up when the composer is wiped, so a late send does not write into it.
    @ObservationIgnored private var composerGeneration = 0
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var isHalted = false
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var wantsOlder = false
    @ObservationIgnored private var wantsAnotherRead = false
    @ObservationIgnored private var seenSeq = 0
    @ObservationIgnored private var readSeq = 0
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var unconfirmed: RoomSendRequest?

    static let pollDelay: TimeInterval = 3
    static let longestDelay: TimeInterval = 30

    init(roomID: String, store: RoomsStore) {
        self.roomID = roomID
        self.store = store
        context = store.context
    }

    // MARK: Reading

    /// Reads the room and follows it until the task is cancelled: run it only while the room is on
    /// screen and the app is active.
    public func run() async {
        while !Task.isCancelled {
            guard let delay = await step() else { return }
            if delay > 0 { await sleep(delay) }
        }
    }

    public func enter() { viewers += 1 }

    var isOnScreen: Bool { viewers > 0 }

    /// The room went off screen. Its messages are dropped; what is being written stays.
    public func leave() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        drop()
        if case .failed = phase {} else { phase = .loading }
    }

    /// Starts over, also after access had ended.
    public func reload() {
        guard !isClosed else { return }
        isHalted = false
        failures = 0
        retryAt = .distantPast
        drop()
        phase = .loading
        wake()
    }

    public func loadOlder() {
        guard feed?.olderCursor != nil, !isLoadingOlder else { return }
        isLoadingOlder = true
        wantsOlder = true
        wake()
    }

    /// The newest message is on screen.
    public func markSeen() {
        guard let feed, feed.latestPublicSeq > max(seenSeq, readSeq) else { return }
        seenSeq = feed.latestPublicSeq
        wake()
    }

    private func wake() {
        wantsAnotherRead = true
        sleeper?.cancel()
    }

    private func sleep(_ seconds: TimeInterval) async {
        if wantsAnotherRead { return }
        let sleeper = Task { _ = try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        self.sleeper = sleeper
        await withTaskCancellationHandler { await sleeper.value } onCancel: { sleeper.cancel() }
    }

    /// One read or read receipt. Returns how long to wait before the next, or nil to stop.
    func step() async -> TimeInterval? {
        guard !isClosed, !isHalted, context.hasRooms else { return nil }
        // Another window of this room is reading.
        guard !isReading else { return 1 }
        let wait = retryAt.timeIntervalSinceNow
        if wait > 0 {
            wantsAnotherRead = false
            return wait
        }
        isReading = true
        defer { isReading = false }
        wantsAnotherRead = false
        let generation = generation
        let older = wantsOlder
        wantsOlder = false
        let prior = feed
        do {
            if let prior, !older, seenSeq > readSeq {
                let seq = seenSeq
                let sent: RoomAccepted? = try await context.whileCurrent {
                    try await $0.relay.room(
                        .read(roomID: prior.room.id, publicSeq: seq), workspaceID: $0.workspaceID, tokens: $0.tokens)
                }
                guard sent != nil else { return nil }
                guard generation == self.generation else { return 0 }
                readSeq = seq
                await store?.refreshList()
                return 0
            }
            let roomID = roomID
            let answer = try await context.whileCurrent {
                try await Self.read(roomID: roomID, prior: prior, older: older, $0)
            }
            guard let (next, more) = answer else { return nil }
            guard generation == self.generation else { return 0 }
            failures = 0
            staleFailure = nil
            readSeq = max(readSeq, next.room.lastReadPublicSeq)
            let roomChanged = prior.map { $0.room != next.room } ?? false
            feed = next
            phase = .loaded
            if older { isLoadingOlder = false }
            settleUnconfirmed()
            keepComposerHonest()
            if roomChanged { store?.update(next.room) }
            return more || wantsAnotherRead ? 0 : Self.pollDelay
        } catch {
            guard generation == self.generation else { return 0 }
            if Task.isCancelled {
                wantsOlder = older
                return nil
            }
            isLoadingOlder = false
            // A failed read receipt never holds back the next look at access and messages.
            seenSeq = readSeq
            return await handle(error)
        }
    }

    private func handle(_ error: Error) async -> TimeInterval? {
        failures += 1
        let failure = LoadFailure(error)
        var expired = false
        var retryAfter = 0
        if case .server(let status, let code, _, let wait, _)? = (error as? RelayFailure)?.relayError {
            expired = status == 410 || code == "cursor_expired"
            retryAfter = wait ?? 0
        }
        if (expired && feed != nil) || (error is PolicyChanged && failures < 3) {
            policyPurge()
            await store?.refreshList()
            return 0
        }
        if !expired && (failure.endsRoomAccess || failure.kind == .invalid) {
            lose(failure)
            await store?.refreshList()
            return nil
        }
        retryAt = Date().addingTimeInterval(TimeInterval(retryAfter))
        if feed == nil { phase = .failed(failure) } else { staleFailure = failure }
        let backoff = min(Self.longestDelay, 2 * pow(2, Double(min(4, failures))))
        return max(backoff, TimeInterval(retryAfter))
    }

    nonisolated private static func read(
        roomID: String, prior: RoomFeed?, older: Bool, _ context: WorkspaceContext
    ) async throws -> (RoomFeed, Bool) {
        let workspaceID = context.workspaceID
        let tokens = context.tokens
        @Sendable func details() async throws -> RoomDetails {
            let answer = try await context.relay.room(.get(roomID: roomID), workspaceID: workspaceID, tokens: tokens)
            guard answer.room.id == roomID else { throw RelayError.decoding(requestID: "") }
            return answer
        }
        func own(_ messages: [RoomMessage]) -> [RoomMessage] { messages.filter { $0.roomID == roomID } }

        guard var feed = prior else {
            async let metadata = details()
            async let newest = context.relay.room(.messages(roomID: roomID), workspaceID: workspaceID, tokens: tokens)
            let (info, page) = try await (metadata, newest)
            guard page.policyEpoch == info.room.policyEpoch else { throw PolicyChanged() }
            return (RoomFeed(
                room: info.room, members: info.members.items, agents: info.agents.items,
                messages: own(page.messages.items.reversed()), cursor: page.snapshotCursor,
                olderCursor: page.nextCursor, latestPublicSeq: page.lastPublicSeq,
                hasUnreadable: page.messages.unreadableCount > 0), false)
        }
        if older, let olderCursor = feed.olderCursor {
            let page = try await context.relay.room(
                .messages(roomID: roomID, cursor: olderCursor), workspaceID: workspaceID, tokens: tokens)
            guard page.policyEpoch == feed.room.policyEpoch else { throw PolicyChanged() }
            feed.messages = RoomFeed.merged(own(page.messages.items.reversed()), feed.messages)
            // The same cursor again would read the same page for ever.
            feed.olderCursor = page.nextCursor == olderCursor ? nil : page.nextCursor
            feed.hasUnreadable = feed.hasUnreadable || page.messages.unreadableCount > 0
            return (feed, false)
        }
        let page = try await context.relay.room(
            .sync(roomID: roomID, cursor: feed.cursor), workspaceID: workspaceID, tokens: tokens)
        guard page.policyEpoch == feed.room.policyEpoch else { throw PolicyChanged() }
        if page.hasMore && page.nextCursor == feed.cursor { throw RelayError.decoding(requestID: "") }
        let messages = own(page.events.items.compactMap(\.message))
        // An event that brought no message changed the room itself.
        if page.events.items.contains(where: { $0.message == nil }) {
            let info = try await details()
            guard info.room.policyEpoch == feed.room.policyEpoch else { throw PolicyChanged() }
            feed.room = info.room
            feed.members = info.members.items
            feed.agents = info.agents.items
        }
        feed.messages = RoomFeed.merged(feed.messages, messages)
        feed.cursor = page.nextCursor
        feed.latestPublicSeq = messages.reduce(feed.latestPublicSeq) { max($0, $1.publicSeq ?? 0) }
        feed.hasUnreadable = feed.hasUnreadable || page.events.unreadableCount > 0
        return (feed, page.hasMore)
    }

    // MARK: Throwing away

    private func drop() {
        generation += 1
        feed = nil
        staleFailure = nil
        isLoadingOlder = false
        wantsOlder = false
        seenSeq = 0
        readSeq = 0
        acceptStates = [:]
    }

    /// The access rules changed. Nothing read under the old ones stays, and nobody chosen before
    /// gets a private message without being chosen again.
    private func policyPurge() {
        drop()
        phase = .loading
        // A message already on its way keeps showing whom it was addressed to.
        guard unconfirmed == nil else { return }
        replyTargetID = nil
        recipients = []
    }

    private func wipeComposer() {
        composerGeneration += 1
        sendState = .idle
        draft = ""
        replyTargetID = nil
        isPrivate = false
        recipients = []
        unconfirmed = nil
        sendAllowedAt = nil
    }

    /// Access to the room ended: nothing of it is kept, and it is not asked for again by itself.
    func lose(_ failure: LoadFailure) {
        drop()
        wipeComposer()
        isHalted = true
        phase = .failed(failure)
        store?.forget(roomID)
    }

    func close() {
        isClosed = true
        drop()
        wipeComposer()
        phase = .loading
        sleeper?.cancel()
    }

    // MARK: What the person may do

    public var selfUserID: String? { store?.directory?.selfUserID }

    public var isDirect: Bool { feed?.room.kind == .dm }

    public var mayPost: Bool {
        guard let room = feed?.room else { return false }
        return room.status == .active && room.role.mayPost
    }

    public var replyTarget: RoomMessage? {
        feed?.messages.first { $0.id == replyTargetID && $0.mayBeRepliedTo }
    }

    /// Agents that can be asked here now.
    public var askableAgents: [RoomAgent] {
        guard context.hasRoomAgents, !isDirect, !isPrivate else { return [] }
        return feed?.agents ?? []
    }

    /// Whether agents can read what is sent now, so the person is asked before the first such message.
    public var reachesAgents: Bool {
        context.hasRoomAgents && !isDirect && !isPrivate && feed?.agents.isEmpty == false
    }

    /// Whether the person must be asked before this goes out. A retry is asked again: access can be
    /// withdrawn, or the AI processor change, after the first attempt.
    public func needsAIConsent(_ consent: any ChatAIConsent) -> Bool {
        reachesAgents && !consent.isAllowed(workspaceID: context.workspaceID)
    }

    /// Who a private message can be addressed to.
    public var possibleRecipients: [RoomMember] {
        feed?.members.filter { $0.userID != selfUserID && store?.directory?.name(of: $0.userID) != nil } ?? []
    }

    private var isAudienceValid: Bool {
        guard isPrivate else { return true }
        let allowed = Set(possibleRecipients.map(\.userID))
        return !recipients.isEmpty && recipients.count <= RoomSendRequest.mostRecipients && recipients.isSubset(of: allowed)
    }

    public var isTooLong: Bool { draft.unicodeScalars.count > RoomSendRequest.longestBody }

    public var canSend: Bool {
        guard mayPost, staleFailure == nil, sendAllowedAt.map({ $0 <= Date() }) ?? true else { return false }
        switch sendState {
        case .sending, .conflict: return false
        case .unconfirmed: return true
        case .idle, .failed:
            return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isTooLong && isAudienceValid
        }
    }

    /// The text and audience cannot change while a message is on the way or unconfirmed.
    public var isComposerLocked: Bool {
        switch sendState {
        case .sending, .unconfirmed, .conflict: return true
        case .idle, .failed: return false
        }
    }

    public func reply(to message: RoomMessage?) {
        guard !isComposerLocked else { return }
        replyTargetID = message.flatMap { $0.mayBeRepliedTo ? $0.id : nil }
    }

    public func setPrivate(_ value: Bool) {
        guard !isComposerLocked, !isDirect else { return }
        isPrivate = value
        recipients = []
    }

    public func toggleRecipient(_ userID: String) {
        guard !isComposerLocked, isPrivate else { return }
        if recipients.remove(userID) == nil { recipients.insert(userID) }
    }

    /// Puts `@agent` at the end of the text, which is how an agent is asked.
    public func mention(_ agent: RoomAgent) {
        guard !isComposerLocked else { return }
        let before = String(draft.reversed().drop(while: \.isWhitespace).reversed())
        draft = before.isEmpty ? "@\(agent.key) " : "\(before) @\(agent.key) "
    }

    // MARK: Sending

    public func send() async {
        guard canSend, let feed else { return }
        let retry = unconfirmed
        // The whole message is fixed here, with its audience and what it answers.
        let request = retry ?? RoomSendRequest(
            roomID: feed.room.id, body: draft, clientMessageID: UUID().uuidString.lowercased(),
            recipients: isPrivate ? recipients.sorted() : [], replyToID: replyTarget?.id)
        let composer = composerGeneration
        let epoch = feed.room.policyEpoch
        let ownID = selfUserID
        sendState = .sending
        do {
            if retry != nil {
                let page = try await context.whileCurrent {
                    try await $0.relay.room(
                        .messages(roomID: request.roomID), workspaceID: $0.workspaceID, tokens: $0.tokens)
                }
                guard let page, composer == composerGeneration else { return }
                if page.policyEpoch != epoch {
                    sendState = .unconfirmed
                    policyPurge()
                    return wake()
                }
                if page.messages.items.contains(where: { Self.isOwn($0, request, ownID) }) {
                    return sent()
                }
            }
            let answer = try await context.whileCurrent {
                try await $0.relay.room(.send(request), workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard let answer, composer == composerGeneration else { return }
            guard answer.message.clientMessageID == request.clientMessageID, answer.message.sender == .human else {
                throw RelayError.decoding(requestID: "")
            }
            sent()
        } catch {
            guard composer == composerGeneration else { return }
            sendFailed(error, request, wasRetry: retry != nil)
        }
    }

    private static func isOwn(_ message: RoomMessage, _ request: RoomSendRequest, _ ownID: String?) -> Bool {
        message.sender == .human && message.clientMessageID == request.clientMessageID && message.senderUserID == ownID
    }

    private func sent() {
        wipeComposer()
        wake()
    }

    private func sendFailed(_ error: Error, _ request: RoomSendRequest, wasRetry: Bool) {
        let failure = LoadFailure(error)
        if failure.code == "idempotency_conflict" {
            unconfirmed = request
            sendState = .conflict
            return wake()
        }
        if case .server(_, _, _, let wait?, _)? = (error as? RelayFailure)?.relayError {
            sendAllowedAt = Date().addingTimeInterval(TimeInterval(wait))
        }
        if wasRetry || DecisionResult(writeFailure: error).outcome == .unknown {
            unconfirmed = request
            // What a retry sends, also where the access rules changed while it was on the way.
            isPrivate = !request.recipients.isEmpty
            recipients = Set(request.recipients)
            replyTargetID = request.replyToID
            sendState = .unconfirmed
        } else {
            sendState = .failed(failure)
        }
        // A refusal about access is settled by reading again, which purges if the access is gone.
        if failure.endsRoomAccess { policyPurge() }
        wake()
    }

    /// The message turned up by itself, so nothing is left to retry.
    private func settleUnconfirmed() {
        guard sendState == .unconfirmed, let unconfirmed, let feed,
              feed.messages.contains(where: { Self.isOwn($0, unconfirmed, selfUserID) }) else { return }
        wipeComposer()
    }

    /// A reply or recipient that is no longer possible is not kept silently.
    private func keepComposerHonest() {
        guard !isComposerLocked else { return }
        if replyTargetID != nil, replyTarget == nil { replyTargetID = nil }
        recipients.formIntersection(possibleRecipients.map(\.userID))
    }

    /// Leaves an unconfirmed or conflicting message behind. It is not sent again.
    public func discard() {
        guard sendState != .sending else { return }
        wipeComposer()
    }

    // MARK: Private results

    public func hasAccepted(_ taskID: String) -> Bool {
        acceptStates[taskID] == .accepted
            || feed?.messages.contains { $0.isPrivate && $0.phase == "accepted" && $0.taskID == taskID } == true
    }

    public func mayAccept(_ message: RoomMessage) -> Bool {
        guard message.isPrivate, message.sender == .agent, message.phase == "completed",
              let task = message.taskID else { return false }
        return !hasAccepted(task)
    }

    public func accept(_ message: RoomMessage) async {
        guard mayAccept(message), let task = message.taskID, acceptStates[task] != .sending else { return }
        acceptStates[task] = .sending
        let generation = generation
        let roomID = roomID
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.room(
                    .accept(roomID: roomID, taskID: task), workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard answer != nil, generation == self.generation else { return }
            acceptStates[task] = .accepted
        } catch {
            guard generation == self.generation else { return }
            if LoadFailure(error).endsRoomAccess { return reload() }
            acceptStates[task] = .failed
        }
        wake()
    }

    // MARK: Members, agents and history

    private var role: RoomRole { feed?.room.role ?? .unknown }

    public var mayManage: Bool {
        feed?.room.kind == .room && feed?.room.status == .active && role.mayManage
    }

    public func mayRemove(_ member: RoomMember) -> Bool {
        mayManage && member.userID != selfUserID && (role == .owner || !member.role.mayManage)
    }

    public func mayChangeHistory(of member: RoomMember) -> Bool {
        mayManage && role == .owner && member.userID != selfUserID
    }

    /// Name, topic and visibility: an owner or admin of a group, never of a direct message.
    public var mayEditDetails: Bool { mayManage }

    public var mayChangeDefaults: Bool { mayManage && role == .owner }

    public var mayAddAgents: Bool { mayManage && context.hasRoomAgents }

    /// The only owner cannot leave the group without one.
    public var mayLeave: Bool {
        guard let feed, feed.room.kind == .room, selfUserID != nil else { return false }
        return feed.room.role != .owner || feed.members.filter { $0.role == .owner }.count > 1
    }

    public var assignableRoles: [RoomRole] {
        role == .owner ? [.member, .admin, .owner, .viewer, .suggest] : [.member, .viewer, .suggest]
    }

    public func add(people: [String], agents: [String], role: RoomRole) async {
        guard mayManage, mayAddAgents || agents.isEmpty, assignableRoles.contains(role) else { return }
        let roomID = roomID
        await change { try await RoomsStore.invite(people: people, agents: agents, to: roomID, role: role, $0) }
    }

    public func remove(_ member: RoomMember) async {
        guard mayRemove(member) else { return }
        let roomID = roomID
        await change {
            _ = try await $0.relay.room(
                .removeMember(roomID: roomID, userID: member.userID), workspaceID: $0.workspaceID, tokens: $0.tokens)
        }
    }

    public func remove(_ agent: RoomAgent) async {
        guard mayManage else { return }
        let roomID = roomID
        await change {
            _ = try await $0.relay.room(
                .removeAgent(roomID: roomID, agentKey: agent.key), workspaceID: $0.workspaceID, tokens: $0.tokens)
        }
    }

    public func setHistory(_ history: RoomHistory, for member: RoomMember) async {
        guard mayChangeHistory(of: member), history != .unknown else { return }
        let roomID = roomID
        await change {
            _ = try await $0.relay.room(
                .history(roomID: roomID, userID: member.userID, history: history),
                workspaceID: $0.workspaceID, tokens: $0.tokens)
        }
    }

    /// - Parameter version: the room's version when the person started choosing, so a change made
    ///   meanwhile is not overwritten.
    public func setDefaults(newMembers: RoomHistory, returningMembers: RoomHistory, version: Int) async {
        guard mayChangeDefaults, newMembers != .unknown, returningMembers != .unknown else { return }
        let roomID = roomID
        await change {
            _ = try await $0.relay.room(
                .defaults(
                    roomID: roomID, newMembers: newMembers, returningMembers: returningMembers,
                    expectedVersion: version),
                workspaceID: $0.workspaceID, tokens: $0.tokens)
        }
    }

    /// Sends what differs from the room as it was when editing started, against that version, so a
    /// change made meanwhile is not overwritten. True when the server took it, or nothing differed;
    /// otherwise the caller keeps what was typed. After a conflict the room is read again, in place,
    /// before this returns.
    public func updateDetails(from base: Room, name: String, topic: String, visibility: RoomListing) async -> Bool {
        guard mayEditDetails, !isChanging else { return false }
        guard Self.mayUpdate(base, name: name, topic: topic, visibility: visibility) else {
            return Self.cleaned(name) == base.name && Self.cleaned(topic) == base.topic
        }
        let name = Self.cleaned(name)
        let topic = Self.cleaned(topic)
        let roomID = roomID
        isChanging = true
        changeFailed = false
        changeWasStale = false
        defer { isChanging = false }
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.room(
                    .update(
                        roomID: roomID, expectedVersion: base.version,
                        name: name == base.name ? nil : name, topic: topic == base.topic ? nil : topic,
                        visibility: visibility == base.visibility || visibility == .unknown ? nil : visibility),
                    workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard answer != nil else { return false }
            reload()
            return true
        } catch {
            let failure = LoadFailure(error)
            changeWasStale = failure.code == "version_conflict"
            changeFailed = !changeWasStale
            if failure.endsRoomAccess {
                reload()
            } else if changeWasStale {
                await readDetails()
            }
            return false
        }
    }

    /// The room itself again, keeping the messages. A failure is left to the next sync.
    private func readDetails() async {
        let roomID = roomID
        let generation = generation
        let answer = try? await context.whileCurrent {
            try await $0.relay.room(.get(roomID: roomID), workspaceID: $0.workspaceID, tokens: $0.tokens)
        }
        guard let info = answer, generation == self.generation, var next = feed, info.room.id == roomID,
              info.room.policyEpoch == next.room.policyEpoch else { return wake() }
        next.room = info.room
        next.members = info.members.items
        next.agents = info.agents.items
        feed = next
        store?.update(info.room)
    }

    /// Whether there is a change to send and the Gateway's bounds allow it.
    public static func mayUpdate(_ base: Room, name: String, topic: String, visibility: RoomListing) -> Bool {
        let name = cleaned(name)
        let topic = cleaned(topic)
        guard !name.isEmpty, name.unicodeScalars.count <= 160, topic.unicodeScalars.count <= 4096 else { return false }
        return name != base.name || topic != base.topic || (visibility != .unknown && visibility != base.visibility)
    }

    private static func cleaned(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func leaveRoom() async {
        guard mayLeave, let userID = selfUserID, !isChanging else { return }
        isChanging = true
        changeFailed = false
        defer { isChanging = false }
        let roomID = roomID
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.room(
                    .removeMember(roomID: roomID, userID: userID), workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard answer != nil else { return }
            drop()
            wipeComposer()
            isHalted = true
            hasLeft = true
            store?.forget(roomID)
            await store?.refreshList()
        } catch {
            changeFailed = true
            reload()
        }
    }

    /// One change, then the room is read again, whatever the answer was.
    private func change(_ work: @Sendable (WorkspaceContext) async throws -> Void) async {
        guard !isChanging else { return }
        isChanging = true
        changeFailed = false
        changeWasStale = false
        defer { isChanging = false }
        do {
            guard try await context.whileCurrent(work) != nil else { return }
        } catch {
            changeWasStale = LoadFailure(error).code == "version_conflict"
            changeFailed = !changeWasStale
        }
        reload()
    }

    public func dismissChangeFailure() {
        changeFailed = false
        changeWasStale = false
    }
}
