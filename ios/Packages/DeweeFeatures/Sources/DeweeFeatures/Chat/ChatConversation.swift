import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One chat: its messages, draft, progress and cancellation.
///
/// Every conversation owns its own stream task, run id and draft, so opening chat B while A is
/// replying leaves A untouched, and stopping B cancels and aborts only B's run (by B's own
/// `session_key` and `run_id`). The stream is owned here, not by a view, because the relay may abort
/// a run when its client disconnects: leaving the screen must not stop the reply.
///
/// Every message sent is kept beside the draft until its outcome is known, so the end of the app, a
/// workspace switch or the next message meanwhile loses nothing. Each is decided by itself: history
/// shows the ones that arrived, the others go back to the person. None is sent again by the app.
@MainActor
@Observable
public final class ChatConversation: Identifiable {
    public enum Phase: Equatable, Sendable {
        case idle
        case loadingHistory
        /// The files of the next message are on their way; the message itself is not sent yet.
        case uploading
        case streaming
        /// The server is still answering in this chat, but not over a stream of this device: the
        /// reply was started elsewhere, or the connection to it was cut. Its state is asked for.
        case following
        case stopping
    }

    /// Stable local id (navigation, list identity); the session key arrives later for a new chat.
    public let id: String
    public private(set) var sessionKey: String?
    /// Empty until the server named the chat.
    public private(set) var title: String
    public private(set) var transcript = ChatTranscript()
    public private(set) var phase: Phase = .idle
    public private(set) var failure: ChatFailure?
    /// How a reply that was followed without its stream ended, until the next one begins.
    public private(set) var runEnding: ChatRunEnding?
    /// The setup cards of this chat.
    public let setup: ChatSetupCards
    public private(set) var historyLoaded = false
    public private(set) var draftText: String
    /// Files that go with the next message.
    public var attachments: [ChatDraftAttachment] { tray.files }
    /// Why files were not attached or not uploaded, until dismissed or tried again.
    public private(set) var attachmentProblems: [ChatAttachmentProblem] = []
    private var tray = ChatAttachmentTray()

    public var workspaceID: String { services.workspaceID }

    /// The composer text, written through to the draft store on every change.
    public var draft: String {
        get { draftText }
        set {
            // A text field may write once more after the workspace closed; the stored draft (kept on
            // a switch, wiped on sign-out) is no longer this chat's to change.
            guard !isClosed else { return }
            draftText = newValue
            services.drafts.setDraft(newValue, for: draftKey)
        }
    }

    /// Sending waits for the chat's history, so the outcome of a dropped turn can be decided, and for
    /// the decision on what was sent before the app or the workspace was closed.
    public var canSend: Bool {
        !isClosed && phase == .idle && historyLoaded && !(awaitsEarlier && lastUndecided != nil) && !isWaitingFull
            && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isRunning: Bool {
        switch phase {
        case .uploading, .streaming, .following, .stopping: return true
        case .idle, .loadingHistory: return false
        }
    }

    /// Called once a new chat receives its session key, so the list can show it.
    @ObservationIgnored var onSessionStarted: (@MainActor (ChatConversation) -> Void)?
    /// Called with a new chat's session key before anything of the chat is kept under it.
    @ObservationIgnored var onSessionNaming: (@MainActor (ChatConversation, String) -> Void)?
    /// Called when a reply finished or stopped, so the list can refresh titles and times.
    @ObservationIgnored var onTurnEnded: (@MainActor (ChatConversation) -> Void)?

    /// Whether the person still has to agree, in this workspace, that what they type is sent to
    /// the AI model. Until then nothing is sent, files included.
    public var needsAIConsent: Bool { !services.consent.isAllowed(workspaceID: workspaceID) }

    /// The agent a new chat was started with. Once the chat has its session key, that key decides.
    public let newChatAgentKey: String?
    /// The agent this chat talks to, as far as this device knows; nil is the main agent or unknown.
    public private(set) var agentKey: String?

    /// The workspace closed: nothing is stored, attached or sent from here any more.
    @ObservationIgnored private var isClosed = false
    private let services: ChatServices
    private var client: RelayClient { services.client }
    private var tokens: AccessTokenProviding { services.tokens }
    @ObservationIgnored private var draftKey: String
    @ObservationIgnored private var runID: String?
    /// The run that was last seen going and whose end nobody told yet.
    @ObservationIgnored private var untoldRunID: String?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// The full history read under way, if any. Every caller joins it instead of starting a
    /// second read, and reconcile waits for it before reading again.
    @ObservationIgnored private var historyRead: Task<Bool, Never>?
    /// How many callers are waiting on a history read someone else started (tests wait on it).
    @ObservationIgnored private(set) var historyReadJoiners = 0
    /// How many reconcile decisions ran to their end, taken or superseded (tests wait on it).
    @ObservationIgnored private(set) var reconcilesFinished = 0
    /// Counts turns. A run, and the history read after it, act only while their turn is still
    /// the latest, so a superseded run can never end, mark or trim a newer turn.
    @ObservationIgnored private var turn = 0
    /// The messages that were sent and are not settled, oldest first, as the draft store holds them.
    private var turns: [SentTurn] = []
    /// The message sent last from here; the failure shown is about it.
    @ObservationIgnored private var lastTurnID: String?
    /// Messages another conversation of this chat sent, maybe after the one being answered here.
    @ObservationIgnored private var takenTurnIDs: Set<String> = []
    /// Something sent before the app or the workspace was closed is not decided; nothing is sent before.
    private var awaitsEarlier = false
    /// The files of those messages, by message, in memory only, so they can be handed back with the text.
    @ObservationIgnored private var turnFiles: [String: [ChatDraftAttachment]] = [:]
    /// Uploads not used by a message yet. The server keeps an upload for one message only, so one
    /// that went out with a message is never named again.
    @ObservationIgnored private var uploads: [UUID: ChatMediaUpload] = [:]
    @ObservationIgnored private var bufferedDelta = ""
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// The earliest moment a refused message may be sent again, when the server named one.
    public private(set) var retryDate: Date?

    /// Asks for the state of a run this device has no stream for.
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var followedRunID: String?
    /// The run the person last asked to stop, so that asking again never names a newer one. Nil
    /// when that reply had no id yet; an id the server names later is not proof that it is the same run.
    @ObservationIgnored private var stoppedRunID: String?
    /// The server does not answer for this chat's run; not asked again until the chat is reopened.
    @ObservationIgnored private var isStatusRefused = false
    /// The state request that failed last, for the person to quote.
    @ObservationIgnored private var statusRequestID: String?
    /// Messages of unknown outcome are decided once the run that is still going ended.
    @ObservationIgnored private var decidesAfterRun = false
    /// The request that left the outcome open, for the person to quote.
    @ObservationIgnored private var undecidedRequestID: String?
    /// How many looks at the outcome of a turn are under way, so a second one never joins them.
    @ObservationIgnored private var decisionsUnderWay = 0
    /// How many screens show this chat.
    @ObservationIgnored private var viewers = 0
    /// The turn that was replying when the app came back: if its stream turns out to be cut, its
    /// outcome is looked up without being asked.
    @ObservationIgnored private var turnAtReturn: Int?

    /// How many messages are kept at most. At the limit nothing more is sent until one is decided, used
    /// or removed; writing goes on, and none is dropped.
    static let maximumSentTurns = 20
    /// How much their files may take in memory: what one message can carry.
    static let maximumKeptFileBytes = ChatFileSafety.maxFilesPerMessage * ChatFileSafety.maxUploadBytes

    /// History pages read in one go when a chat opens, at the relay's maximum page size.
    static let historyPageLimit = 200
    static let maximumHistoryPages = 20

    /// How long incoming text is gathered before the screen is updated.
    static let deltaInterval: UInt64 = 40_000_000

    /// - Parameters:
    ///   - agentKey: the agent a new chat talks to (nil lets the workspace choose), or the one a
    ///     listed chat already has.
    ///   - localID: the local id of a new chat whose draft was kept from an earlier run, which also
    ///     names its agent; nil starts a fresh one.
    init(services: ChatServices, sessionKey: String?, title: String, agentKey: String? = nil, localID: String? = nil) {
        let id = sessionKey ?? localID ?? Self.newLocalID(agentKey: agentKey)
        let ownAgent = sessionKey == nil ? Self.agentKey(ofNewChat: id) : nil
        self.id = id
        self.services = services
        newChatAgentKey = ownAgent
        self.agentKey = sessionKey == nil ? ownAgent : agentKey
        self.sessionKey = sessionKey
        self.title = title
        // A new chat keeps its draft under its own local id, so two new chats waiting for their
        // session keys never write over each other, and a relaunch finds each one.
        let key = ChatDraftStore.key(workspaceID: services.workspaceID, chat: sessionKey ?? id)
        draftKey = key
        draftText = services.drafts.draft(for: key)
        historyLoaded = sessionKey == nil
        setup = ChatSetupCards(services: services)
        turns = services.drafts.sentTurns(for: key)
        setup.conversation = self
        if !turns.isEmpty { resume() }
    }

    /// Whether some screen shows this chat.
    var isOnScreen: Bool { viewers > 0 }

    /// Local ids of new chats start with this, so their kept drafts can be found after relaunch.
    public static let newChatPrefix = "new-"
    /// The single shared new-chat slot of earlier builds, still read so its draft is not lost.
    static let legacyNewChatDraftName = "new"

    /// Whether a draft's chat name belongs to a new chat that has no session key yet.
    static func isNewChatDraftName(_ name: String) -> Bool {
        name == legacyNewChatDraftName || name.hasPrefix(newChatPrefix)
    }

    /// A new chat's agent is part of its local id, so a draft kept for that agent still goes to it
    /// after a relaunch. An agent key cannot hold the separator.
    private static func newLocalID(agentKey: String?) -> String {
        "\(newChatPrefix)\(UUID().uuidString)" + (agentKey.map { "@\($0)" } ?? "")
    }

    static func agentKey(ofNewChat localID: String) -> String? {
        guard let separator = localID.firstIndex(of: "@") else { return nil }
        let key = String(localID[localID.index(after: separator)...])
        return ChatTurnRequest.isAgentKey(key) ? key : nil
    }

    /// True for a new chat that holds a message nobody but this device may have. It is in no list, so
    /// starting a new chat leads back to it.
    var isNewChatWithKeptMessages: Bool { sessionKey == nil && !isRunning && !turns.isEmpty }

    /// True for a new chat nothing was sent from yet.
    public var isUnstartedNewChat: Bool { sessionKey == nil && transcript.messages.isEmpty && !isRunning }

    // MARK: Opening, leaving, coming back

    /// The chat is on screen: reads its history and asks whether a reply is still running in it. A
    /// turn of unknown outcome is looked up. Nothing is sent.
    public func open() async {
        viewers += 1
        isStatusRefused = false
        if hasUndecidedFailure, phase == .idle {
            retry()
            return
        }
        if !historyLoaded {
            await loadHistory()
        } else if phase == .idle, failure == nil, sessionKey != nil {
            _ = try? await followHistory(for: turn)
        }
        await decideEarlierTurns()
        followRunIfAny()
        await setup.turnEnded()
    }

    /// The chat left the screen: its state is no longer asked for. A reply streaming to this device
    /// goes on.
    public func leave() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        setup.leave()
        statusTask?.cancel()
        statusTask = nil
        guard phase == .following else { return }
        phase = .idle
        keepUndecided()
    }

    /// The app came back to the foreground.
    func catchUp() {
        if viewers > 0 { Task { [weak self] in await self?.setup.turnEnded() } }
        switch phase {
        case .streaming:
            turnAtReturn = turn
        case .following:
            statusTask?.cancel()
            statusTask = nil
            followRunIfAny()
        case .idle:
            if hasUndecidedFailure {
                retry()
            } else if viewers > 0, historyLoaded, failure == nil, sessionKey != nil {
                let token = turn
                Task { [weak self] in
                    _ = try? await self?.followHistory(for: token)
                    await self?.decideEarlierTurns()
                    self?.followRunIfAny()
                }
            }
        case .loadingHistory, .uploading, .stopping:
            break
        }
    }

    private var hasUndecidedFailure: Bool {
        if case .reconcile? = failure?.recovery { return true }
        return false
    }

    // MARK: Messages that are not settled

    /// The messages that did not arrive, or that no history can decide, and that are not in the chat
    /// itself: the person copies them, puts them into the composer or removes them.
    public var waitingMessages: [SentTurn] {
        turns.filter { $0.standing != .undecided && !transcript.showsLocally($0.id) }
    }

    /// Too many messages are kept to send another one.
    public var isWaitingFull: Bool { turns.count >= Self.maximumSentTurns }

    private var lastUndecided: SentTurn? { turns.last { $0.standing == .undecided } }

    /// Puts a waiting message above what is being written, with its files.
    public func useWaitingMessage(_ id: String) {
        guard !isClosed, phase != .uploading, waitingMessages.contains(where: { $0.id == id }) else { return }
        clearResend(of: id)
        moveToComposer(id)
        save()
    }

    public func removeWaitingMessage(_ id: String) {
        guard !isClosed, waitingMessages.contains(where: { $0.id == id }) else { return }
        clearResend(of: id)
        forget(id)
        save()
    }

    /// A message that is used or removed is not offered for a second send elsewhere.
    private func clearResend(of id: String) {
        guard id == lastTurnID, case .resend? = failure?.recovery else { return }
        failure = nil
        retryDate = nil
    }

    /// Takes up what was not settled when this chat was last open.
    private func resume() {
        if sessionKey == nil { markUnnamed() }
        awaitsEarlier = lastUndecided != nil
        if isComposerEmpty, let first = turns.first(where: { $0.standing == .notSent }) { moveToComposer(first.id) }
        save()
    }

    /// The chat these messages may have started was never named, so it cannot be read back.
    private func markUnnamed() {
        for index in turns.indices where turns[index].standing == .undecided { turns[index].standing = .unnamed }
    }

    /// Writes the kept messages and the composer text in one go.
    private func save() {
        guard !isClosed else { return }
        services.drafts.setSentTurns(turns, for: draftKey, draft: draftText)
    }

    private func forget(_ id: String) {
        turns.removeAll { $0.id == id }
        turnFiles[id] = nil
    }

    /// This message arrived: its copy goes. A stored message settles one sent message
    /// only, so the others it could stand for as well have to find one more in history.
    private func settle(_ id: String) {
        guard let settled = turns.first(where: { $0.id == id }) else { return }
        forget(id)
        for index in turns.indices where turns[index].standing == .undecided { turns[index].noteOther(settled.text) }
    }

    /// Returns a message that did not arrive to the person: into the composer when that is empty,
    /// otherwise beside it, so what is being written stays as it is.
    private func giveBack(_ id: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].standing = .notSent
        transcript.removeUnconfirmed(id)
        if isComposerEmpty { moveToComposer(id) }
    }

    private func moveToComposer(_ id: String) {
        guard let sent = turns.first(where: { $0.id == id }) else { return }
        draftText = isDraftEmpty ? sent.text : "\(sent.text)\n\n\(draftText)"
        attachmentProblems += tray.add(turnFiles[id] ?? [])
        forget(id)
    }

    /// History was read and does not hold these.
    private func giveBackUndecided() {
        awaitsEarlier = false
        for sent in turns where sent.standing == .undecided { giveBack(sent.id) }
        save()
    }

    /// Takes decided messages out of the chat, where they were shown beside a failure; they wait beside
    /// the composer from then on.
    private func liftDecided() {
        for sent in turns where sent.standing != .undecided { transcript.removeUnconfirmed(sent.id) }
    }

    /// Settles what the history just read holds, and shows the rest of the undecided messages again.
    private func takeUpHistory() {
        guard lastUndecided != nil else { return }
        for id in turns.map(\.id) {
            if let sent = turns.first(where: { $0.id == id }), sent.standing == .undecided, Self.historyHolds(sent, in: transcript) {
                settle(id)
            }
        }
        save()
        for sent in turns where sent.standing == .undecided {
            transcript.showUnconfirmed(sent.text, id: sent.id, attachments: (turnFiles[sent.id] ?? []).map(\.sent))
        }
        if lastUndecided == nil {
            awaitsEarlier = false
            if hasUndecidedFailure { failure = nil }
        }
    }

    /// Decides what an earlier turn left open, once the chat was read and nothing else is going on.
    private func decideEarlierTurns() async {
        guard lastUndecided != nil, sessionKey != nil, historyLoaded, failure == nil, phase == .idle,
              decisionsUnderWay == 0, !isClosed
        else { return }
        takeUpHistory()
        if lastUndecided != nil { await reconcile(requestID: nil, token: turn) }
    }

    /// The outcome is still open; looking again is up to the person or to the next visit.
    private func leaveUndecided(requestID: String?) {
        guard let sent = lastUndecided else { return }
        failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(sent.text), requestID: requestID)
    }

    // MARK: History

    /// Reads the whole chat from the start, page by page. A read already under way is joined, not
    /// repeated. Returns whether a read succeeded; false when it failed or could not start
    /// (no session key yet, or a reply is running).
    @discardableResult
    public func loadHistory() async -> Bool {
        if let historyRead { return await join(historyRead) }
        guard sessionKey != nil, phase == .idle || phase == .following else { return false }
        let read = Task { await self.readWholeHistory() }
        historyRead = read
        return await read.value
    }

    private func join(_ read: Task<Bool, Never>) async -> Bool {
        historyReadJoiners += 1
        defer { historyReadJoiners -= 1 }
        return await read.value
    }

    private func readWholeHistory() async -> Bool {
        defer { historyRead = nil }
        guard let sessionKey else { return false }
        if phase == .idle { phase = .loadingHistory }
        defer { if phase == .loadingHistory { phase = .idle } }
        do {
            var fresh = ChatTranscript()
            var paging = ChatHistoryPaging()
            for _ in 0..<Self.maximumHistoryPages {
                let page = try await client.chatHistory(
                    workspaceID: workspaceID,
                    request: ChatHistoryRequest(sessionKey: sessionKey, cursor: paging.cursor, limit: Self.historyPageLimit),
                    tokens: tokens
                )
                fresh.applyHistory(page)
                guard paging.advance(past: page) else { break }
            }
            if phase != .streaming, phase != .stopping {
                transcript = fresh
                takeUpHistory()
            }
            historyLoaded = true
            if failure?.recovery == .reloadHistory { failure = nil }
            return true
        } catch is CancellationError {
            return false
        } catch {
            failure = ChatFailure(kind: .historyUnavailable, recovery: .reloadHistory, requestID: LoadFailure(error).requestID)
            return false
        }
    }

    /// Reads what arrived after the last page, for turn `token`. Pages that arrive after a newer
    /// turn started are not applied. Returns whether the chat was read for this turn.
    @discardableResult
    private func followHistory(for token: Int) async throws -> Bool {
        guard let sessionKey else { return false }
        var paging = ChatHistoryPaging(from: transcript.nextCursor)
        for _ in 0..<Self.maximumHistoryPages {
            let page = try await client.chatHistory(
                workspaceID: workspaceID,
                request: ChatHistoryRequest(sessionKey: sessionKey, cursor: paging.cursor, limit: Self.historyPageLimit),
                tokens: tokens
            )
            guard token == turn else { return false }
            transcript.applyHistory(page)
            takeUpHistory()
            guard paging.advance(past: page) else { break }
        }
        historyLoaded = true
        return true
    }

    // MARK: Run status

    /// Starts asking whether a reply is running here, on a server that can say. While one is, the
    /// chat shows it, and once it ended its answer is read from history. Nothing is sent.
    func followRunIfAny() {
        guard viewers > 0 || decidesAfterRun, services.supports.sessionRunStatus, !isStatusRefused,
              sessionKey != nil, statusTask == nil, phase != .uploading, phase != .streaming, phase != .stopping
        else { return }
        let token = turn
        statusTask = Task { [weak self] in await self?.watchRun(for: token) }
    }

    /// Asks until the run ended, waiting longer each time. A failed, unreadable or late answer says
    /// nothing about the run, so it never clears one that is shown.
    private func watchRun(for token: Int) async {
        var backoff = ChatRunBackoff()
        while true {
            let answer = await askRun()
            guard owns(token) else { return }
            var retryAfter: Int?
            switch answer {
            case .running(let runID):
                let previous = followedRunID
                followedRunID = runID ?? previous
                untoldRunID = runID ?? untoldRunID
                phase = .following
                // Another run is going, so the one that was to be stopped is over. When that one never had
                // a name, nothing tells it from this one, so the run is shown with its own Stop instead.
                if failure?.recovery == .stopAgain, let runID, stoppedRunID != runID { failure = nil }
                if let runID, let previous, previous != runID {
                    // Another run took over, so the one before has its answer stored.
                    _ = try? await followHistory(for: token)
                    guard owns(token) else { return }
                }
            case .idle(let lastRun):
                tellEnding(lastRun)
                await runEnded(token)
                return
            case .refused:
                isStatusRefused = true
                await runEnded(token)
                return
            case .unknown(let seconds):
                if phase == .stopping { phase = .following }
                retryAfter = seconds
            }
            do { try await services.sleep(backoff.delay(retryAfter: retryAfter)) } catch { return }
            guard owns(token) else { return }
        }
    }

    private func askRun() async -> ChatRunAnswer {
        guard services.supports.sessionRunStatus, !isStatusRefused, let sessionKey else { return .refused }
        statusRequestID = nil
        do {
            return ChatRunAnswer(try await client.sessionStatus(workspaceID: workspaceID, sessionKey: sessionKey, tokens: tokens))
        } catch {
            statusRequestID = LoadFailure(error).requestID
            return ChatRunAnswer(error)
        }
    }

    /// Says how the followed run ended. Only the server's word about that very run counts: with no
    /// word the outcome is unknown, never completed.
    private func tellEnding(_ lastRun: ChatLastRun?) {
        guard let untoldRunID, services.supports.sessionLastRun else { return }
        self.untoldRunID = nil
        runEnding = lastRun.flatMap { $0.runID == untoldRunID ? ChatRunEnding($0) : nil } ?? .unknown
    }

    /// No run is going any more (or the server stopped saying): history has the outcome.
    private func runEnded(_ token: Int) async {
        statusTask = nil
        followedRunID = nil
        let wasShown = phase == .following || phase == .stopping
        if wasShown { phase = .idle }
        let isStopSettled = failure?.recovery == .stopAgain && !isStatusRefused
        if failure?.recovery == .stopAgain { failure = nil }
        if decidesAfterRun {
            decidesAfterRun = false
            await decide(requestID: undecidedRequestID, token: token)
        } else if wasShown || isStopSettled {
            _ = try? await followHistory(for: token)
            onTurnEnded?(self)
            await decideEarlierTurns()
        }
        await setup.turnEnded()
    }

    /// Undecided messages whose run is no longer watched stay undecided, never forgotten.
    private func keepUndecided() {
        guard decidesAfterRun else { return }
        decidesAfterRun = false
        leaveUndecided(requestID: undecidedRequestID)
    }

    // MARK: Composer

    /// How many more files the next message can carry.
    public var attachmentRoom: Int { services.supports.chatAttachments ? tray.room : 0 }

    /// Adds chosen files to the next message, or says why one was not added. Nothing is uploaded yet.
    public func attach(_ files: [ChatDraftAttachment]) {
        guard !isClosed, phase != .uploading, !files.isEmpty else { return }
        guard services.supports.chatAttachments else {
            attachmentProblems = [ChatAttachmentProblem(kind: .unsupported, fileName: nil)]
            return
        }
        attachmentProblems = tray.add(files)
    }

    /// Reports files the device could not read, or that were too large to read at all.
    public func reportAttachmentProblems(_ problems: [ChatAttachmentProblem]) {
        guard !isClosed else { return }
        attachmentProblems += problems
    }

    public func removeAttachment(_ id: UUID) {
        guard phase != .uploading else { return }
        tray.remove(id)
        uploads[id] = nil
    }

    public func dismissAttachmentProblems() { attachmentProblems = [] }

    /// Puts a message as a quote above what is being typed.
    public func quote(_ message: ChatMessage) {
        draft = ChatText.quoting(message.content, above: draftText)
    }

    private var isDraftEmpty: Bool { draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isComposerEmpty: Bool { isDraftEmpty && tray.isEmpty }

    /// Suggestions fit only a chat that is at rest with nothing being written.
    public var suggestions: [ChatSuggestion] {
        guard phase == .idle, historyLoaded, failure == nil, isComposerEmpty else { return [] }
        return ChatSuggestion.offered(isFresh: transcript.messages.isEmpty, lastAnswer: transcript.messages.last)
    }

    /// Whether the person already wrote exactly this, so it is not suggested again.
    public func hasAsked(_ text: String) -> Bool {
        transcript.messages.contains { $0.role == .user && $0.content.caseInsensitiveCompare(text) == .orderedSame }
    }

    /// Puts a suggestion into the empty composer, to be read and changed before it is sent.
    public func stage(_ text: String) {
        guard isComposerEmpty else { return }
        draft = text
    }

    /// A report about one of this chat's answers. It is only prepared; nothing is sent.
    public func report(on message: ChatMessage) -> AnswerReport {
        let earlier = transcript.messages.prefix { $0.id != message.id }
        return AnswerReport(message: message, question: earlier.last { $0.role == .user }?.content, sessionKey: sessionKey)
    }

    func handOverDraft(to other: ChatConversation) {
        guard other !== self, other.isComposerEmpty else { return }
        other.draftText = draftText
        _ = other.tray.add(tray.takeAll())
        other.turns += turns
        other.turnFiles.merge(turnFiles) { $1 }
        // Saved there before it goes here, so an end of the app in between loses nothing.
        other.save()
        draftText = ""
        turns = []
        turnFiles = [:]
        save()
    }

    // MARK: Sending

    public func send() {
        guard canSend, !needsAIConsent else { return }
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = nil
        attachmentProblems = []
        liftDecided()
        if tray.isEmpty {
            draftText = ""
            start(text, files: [], media: [])
        } else {
            upload(tray.files, for: text)
        }
    }

    /// Uploads the files, then sends the message with them. Text and files stay in the composer
    /// until every file is up, so a failed or stopped upload loses nothing.
    private func upload(_ files: [ChatDraftAttachment], for text: String) {
        guard services.supports.chatAttachments else {
            attachmentProblems = [ChatAttachmentProblem(kind: .unsupported, fileName: nil)]
            return
        }
        beginWork(.uploading)
        let token = turn
        streamTask = Task { [weak self] in await self?.uploadAndStart(files, text: text, token: token) }
    }

    private func uploadAndStart(_ files: [ChatDraftAttachment], text: String, token: Int) async {
        guard owns(token) else { return }
        for file in files where uploads[file.id] == nil {
            // Consent can be withdrawn while files are going up.
            guard !needsAIConsent else { return endUpload() }
            do {
                let upload = try await client.uploadChatMedia(
                    workspaceID: workspaceID, data: file.data, fileName: file.fileName, contentType: file.mimeType,
                    tokens: tokens)
                guard owns(token) else { return }
                uploads[file.id] = upload
            } catch {
                guard owns(token) else { return }
                endUpload()
                attachmentProblems = [ChatAttachmentProblem(uploading: file.fileName, error)]
                return
            }
        }
        guard !needsAIConsent else { return endUpload() }
        let media = files.compactMap { uploads[$0.id] }
        uploads = [:]
        _ = tray.takeAll()
        // Text changed while the files went up is the start of the next message.
        if draftText.trimmingCharacters(in: .whitespacesAndNewlines) == text { draftText = "" }
        start(text, files: files, media: media)
    }

    /// The files did not all go up; text and files are still in the composer.
    private func endUpload() {
        phase = .idle
        streamTask = nil
    }

    /// Records the person's yes for this workspace without sending anything.
    public func allowAI() {
        guard !isClosed else { return }
        services.consent.setAllowed(true, workspaceID: workspaceID)
    }

    /// Records the person's yes for this workspace, then sends the draft.
    public func allowAIAndSend() {
        guard !isClosed else { return }
        services.consent.setAllowed(true, workspaceID: workspaceID)
        send()
    }

    /// Claims the chat for a new turn. Everything started for an earlier one is dropped.
    private func beginWork(_ phase: Phase) {
        turn += 1
        statusTask?.cancel()
        statusTask = nil
        followedRunID = nil
        stoppedRunID = nil
        decidesAfterRun = false
        retryDate = nil
        runEnding = nil
        untoldRunID = nil
        self.phase = phase
    }

    /// - Parameter earlier: the message this one replaces, when it is sent again.
    private func start(_ text: String, files: [ChatDraftAttachment], media: [ChatMediaUpload], replacing earlier: String? = nil) {
        if let earlier {
            transcript.removeUnconfirmed(earlier)
            forget(earlier)
        }
        // The history read after this turn is of the chat it starts, which an earlier unnamed one is not in.
        if sessionKey == nil { markUnnamed() }
        liftDecided()
        let open = Set(turns.map(\.id))
        let mine = transcript.messages.filter { $0.role == .user && !open.contains($0.id) }
        var sent = SentTurn(text: text, messagesBefore: mine.filter { $0.delivery == .stored }.count)
        for other in mine where other.delivery == .sent { sent.noteOther(other.content) }
        // Kept before anything is sent, in the same write that empties the composer. Files are not kept.
        // A new chat waiting for its session key keeps both in its own slot (its local id) until
        // `adopt` moves them under the Gateway's key.
        turns.append(sent)
        lastTurnID = sent.id
        save()
        transcript.beginTurn(text, id: sent.id, attachments: files.map(\.sent))
        keep(files, of: sent.id)
        beginWork(.streaming)
        runID = nil
        let token = turn
        let request = ChatTurnRequest(
            message: text, sessionKey: sessionKey, agentKey: sessionKey == nil ? newChatAgentKey : nil, media: media)
        streamTask = Task { [weak self] in
            await self?.run(request, token: token)
        }
    }

    /// Keeps the newest files within the limit; an older message then comes back as text only.
    private func keep(_ files: [ChatDraftAttachment], of id: String) {
        if !files.isEmpty { turnFiles[id] = files }
        var room = Self.maximumKeptFileBytes
        for sent in turns.reversed() {
            guard let kept = turnFiles[sent.id] else { continue }
            room -= kept.reduce(0) { $0 + $1.data.count }
            if room < 0 { turnFiles[sent.id] = nil }
        }
    }

    /// Whether turn `token` still owns this chat's state.
    private func owns(_ token: Int) -> Bool { token == turn && !Task.isCancelled }

    private func run(_ request: ChatTurnRequest, token: Int) async {
        let text = request.message
        var requestID: String?
        do {
            let handle = try await client.openChatTurn(workspaceID: workspaceID, request: request, tokens: tokens)
            requestID = handle.requestID
            for try await update in handle.updates {
                guard owns(token) else { return }
                switch update.event {
                case .started(let runID, let key):
                    self.runID = runID
                    untoldRunID = runID
                    if sessionKey == nil, let key, !key.isEmpty { adopt(sessionKey: key) }
                case .messageDelta(let delta) where update.files.isEmpty:
                    buffer(delta, for: token)
                case .messageDelta:
                    flushDeltas()
                    transcript.apply(update)
                case .messageCompleted:
                    flushDeltas()
                    transcript.apply(update)
                    untoldRunID = nil
                    await finishTurn(token)
                case .error(let frame):
                    untoldRunID = nil
                    flushDeltas()
                    transcript.endTurn(stopped: false)
                    end(with: ChatFailure.from(frame: frame, turnText: text, requestID: handle.requestID), mayHaveLanded: frame.turnAccepted)
                case .stopped:
                    untoldRunID = nil
                    flushDeltas()
                    transcript.endTurn(stopped: true)
                    end(with: ChatFailure(kind: .accessEnded, recovery: .none, requestID: handle.requestID), mayHaveLanded: true)
                case .setupCard:
                    setup.streamedCard()
                case .thinkingDelta, .unknown, .malformed:
                    break
                }
            }
            guard owns(token) else { return }
            if phase == .streaming {
                // The events ended without a terminal frame the client could read.
                flushDeltas()
                transcript.endTurn(stopped: false)
                end(with: ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: requestID), mayHaveLanded: true)
            }
        } catch {
            guard owns(token), !(error is CancellationError) else { return }
            flushDeltas()
            transcript.endTurn(stopped: false)
            // Once the stream opened, the Gateway accepted the turn: its outcome must be reconciled.
            // Before that, a failure that may have reached the Gateway is reconciled as well.
            let mayHaveLanded = requestID != nil || ChatFailure.streamOpenMayHaveLanded(error)
            end(with: ChatFailure.from(error, turnText: text, mayHaveLanded: mayHaveLanded), mayHaveLanded: mayHaveLanded)
        }
    }

    /// Gathers text for a moment instead of redrawing the reply for every few letters.
    private func buffer(_ delta: String, for token: Int) {
        bufferedDelta += delta
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.deltaInterval)
            guard !Task.isCancelled, let self, self.owns(token) else { return }
            self.flushDeltas()
        }
    }

    private func flushDeltas() {
        flushTask?.cancel()
        flushTask = nil
        guard !bufferedDelta.isEmpty else { return }
        transcript.apply(ChatStreamEvent.messageDelta(bufferedDelta))
        bufferedDelta = ""
    }

    private func adopt(sessionKey key: String) {
        onSessionNaming?(self, key)
        sessionKey = key
        let keyed = ChatDraftStore.key(workspaceID: workspaceID, chat: key)
        // The slot is this chat's own, so the draft and the sent messages move with it, after any that
        // are kept under that key already.
        services.drafts.moveDraft(from: draftKey, to: keyed)
        let own = Set(turns.map(\.id))
        turns = services.drafts.sentTurns(for: keyed)
        takenTurnIDs = Set(turns.map(\.id)).subtracting(own)
        draftText = services.drafts.draft(for: keyed)
        draftKey = keyed
        onSessionStarted?(self)
    }

    /// Another conversation of the same chat ends. Its files come here; its text and sent messages are
    /// in the draft store already.
    func takeOver(_ other: ChatConversation) {
        attachmentProblems += tray.add(other.tray.takeAll())
        turnFiles.merge(other.turnFiles) { mine, _ in mine }
        other.shutdown()
    }

    private func finishTurn(_ token: Int) async {
        // Runs after the stored turn was read back, so a card's turn never drops that read.
        defer { Task { [weak self] in await self?.setup.turnEnded() } }
        phase = .idle
        streamTask = nil
        let answered = turns.first { $0.id == lastTurnID }
        if let answered { settle(answered.id) }
        save()
        onTurnEnded?(self)
        // Read the stored turn back so ids are the Gateway's and nothing shows twice. If the read
        // fails, the reply stays as sent from this device; if a new turn starts meanwhile, the
        // read is dropped rather than trimming that turn.
        let read = (try? await followHistory(for: token)) ?? false
        // This turn was answered after the ones before it: once history holds it, it would hold them too.
        guard read, token == turn, let answered, Self.historyHolds(answered, in: transcript) else { return }
        if turns.contains(where: { $0.standing == .undecided && takenTurnIDs.contains($0.id) }) {
            // One taken over from another conversation may have been sent later and be replied to now.
            await decideEarlierTurns()
        } else {
            giveBackUndecided()
        }
    }

    private func end(with failure: ChatFailure, mayHaveLanded: Bool) {
        self.failure = failure
        phase = .idle
        streamTask = nil
        var isResend = false
        if case .resend = failure.recovery { isResend = true }
        // Kept in either case; when it may have arrived, history decides.
        if isResend || !mayHaveLanded, let index = turns.firstIndex(where: { $0.id == lastTurnID }) {
            turns[index].standing = .notSent
            save()
        }
        retryDate = failure.retryAfterSeconds.map { services.now().addingTimeInterval(TimeInterval($0)) }
        if failure.kind == .replyInProgress, isResend, let lastTurnID {
            // The server took nothing: the message is the person's again while the other reply runs.
            giveBack(lastTurnID)
            save()
            self.failure = ChatFailure(kind: .replyInProgress, recovery: .none, requestID: failure.requestID)
            followRunIfAny()
        } else if hasUndecidedFailure, services.supports.sessionRunStatus || turnAtReturn == turn {
            // Cut off, but maybe still running, or cut while the app was away: look it up at once.
            retry()
        }
        onTurnEnded?(self)
        Task { [weak self] in await self?.setup.turnEnded() }
    }

    // MARK: A setup card's turn

    /// Hands a card's stored answer to the agent, in a turn that carries no message. Returns false
    /// when the chat is not free for it now.
    func startContinuation(_ actionID: String, agentKey: String?) -> Bool {
        guard !isClosed, phase == .idle, historyLoaded, let sessionKey, !needsAIConsent,
              failure?.canRetry != true else { return false }
        failure = nil
        liftDecided()
        transcript.beginReply()
        beginWork(.streaming)
        runID = nil
        let token = turn
        let request = ChatTurnRequest(
            continuing: actionID, sessionKey: sessionKey,
            agentKey: agentKey.flatMap { ChatTurnRequest.isAgentKey($0) ? $0 : nil })
        streamTask = Task { [weak self] in await self?.runContinuation(request, actionID: actionID, token: token) }
        return true
    }

    private func runContinuation(_ request: ChatTurnRequest, actionID: String, token: Int) async {
        var requestID: String?
        do {
            let handle = try await client.openChatTurn(workspaceID: workspaceID, request: request, tokens: tokens)
            requestID = handle.requestID
            guard owns(token) else { return abandonHandOver(actionID) }
            setup.handOverTaken(actionID)
            for try await update in handle.updates {
                guard owns(token) else { return }
                switch update.event {
                case .started(let runID, _):
                    self.runID = runID
                    untoldRunID = runID
                case .messageDelta(let delta) where update.files.isEmpty:
                    buffer(delta, for: token)
                case .messageDelta:
                    flushDeltas()
                    transcript.apply(update)
                case .messageCompleted:
                    flushDeltas()
                    transcript.apply(update)
                    untoldRunID = nil
                    phase = .idle
                    streamTask = nil
                    onTurnEnded?(self)
                    _ = try? await followHistory(for: token)
                    await setup.turnEnded()
                case .error(let frame):
                    untoldRunID = nil
                    switch frame.code {
                    case "continuation_sent": break
                    case "setup_result_delivered": setup.handOverUnanswered(actionID)
                    default:
                        if frame.turnAccepted { setup.handOverUnanswered(actionID) } else { setup.handOverNotSent(actionID) }
                    }
                    endContinuation(ChatFailure(
                        kind: .replyFailed, recovery: frame.turnAccepted ? .reloadHistory : .none, requestID: handle.requestID))
                case .stopped:
                    untoldRunID = nil
                    endContinuation(ChatFailure(kind: .accessEnded, recovery: .none, requestID: handle.requestID))
                case .setupCard:
                    setup.streamedCard()
                case .thinkingDelta, .unknown, .malformed:
                    break
                }
            }
            guard owns(token), phase == .streaming else { return }
            endContinuation(ChatFailure(kind: .unknownOutcome, recovery: .reloadHistory, requestID: requestID))
            followRunIfAny()
        } catch {
            guard owns(token), !(error is CancellationError) else {
                // Without a request id the stream never opened, so the card still says it is being sent.
                if requestID == nil { abandonHandOver(actionID) }
                return
            }
            if let refusal = error as? ChatContinuationRefusal {
                endContinuation(nil)
                await setup.handOverRefused(actionID, reason: refusal.reason)
                return
            }
            if case .server(409, "run_in_progress", _, _, _)? = error as? RelayError {
                setup.handOverBusy(actionID)
                endContinuation(nil)
                followRunIfAny()
                return
            }
            if requestID == nil {
                setup.handOverNotSent(actionID)
                let failed = ChatFailure.from(error, turnText: nil, mayHaveLanded: false)
                endContinuation(ChatFailure(kind: failed.kind, recovery: .none, requestID: failed.requestID))
            } else {
                endContinuation(ChatFailure(kind: .unknownOutcome, recovery: .reloadHistory, requestID: requestID))
                followRunIfAny()
            }
            await setup.turnEnded()
        }
    }

    /// A card's turn was stopped or replaced before it opened: the list says whether to offer the
    /// hand-over again.
    private func abandonHandOver(_ actionID: String) {
        setup.handOverNotSent(actionID)
        // Its own task: this one is cancelled, and would cancel the read with it.
        Task { [weak self] in await self?.setup.turnEnded() }
    }

    /// Ends a card's turn without a finished reply; no message of the person is touched.
    private func endContinuation(_ failure: ChatFailure?) {
        flushDeltas()
        transcript.failReply()
        self.failure = failure
        phase = .idle
        streamTask = nil
        onTurnEnded?(self)
    }

    // MARK: Stop

    /// Stops this chat's upload or reply, and only this one.
    public func stop() {
        // The person asked for this end, so it needs no telling.
        untoldRunID = nil
        switch phase {
        case .uploading:
            // No message was sent yet, so there is nothing to stop on the server.
            turn += 1
            streamTask?.cancel()
            streamTask = nil
            phase = .idle
        case .streaming:
            streamTask?.cancel()
            streamTask = nil
            flushDeltas()
            transcript.endTurn(stopped: true)
            // It may have been stopped before the chat had it, so its copy stays until history was read.
            // A chat that was never named has none to read.
            if sessionKey == nil {
                markUnnamed()
                save()
            }
            requestStop(of: runID)
        case .following:
            statusTask?.cancel()
            statusTask = nil
            requestStop(of: followedRunID, wasFollowed: true)
        case .idle, .loadingHistory, .stopping:
            break
        }
    }

    private func requestStop(of run: String?, wasFollowed: Bool = false) {
        phase = .stopping
        stoppedRunID = run
        let key = sessionKey
        let token = turn
        Task { [weak self] in
            await self?.confirmStop(sessionKey: key, runID: run, wasFollowed: wasFollowed, token: token)
        }
    }

    /// Asks again about a reply that was stopped before it had an id. An abort that names no run stops
    /// whatever the chat runs by now, so none is sent a second time: the server is asked what runs, and a
    /// named run is shown with its own Stop. A server that cannot say ends a reply with its stream, and
    /// history has the outcome.
    private func checkUnnamedStop() {
        statusTask?.cancel()
        statusTask = nil
        followRunIfAny()
        guard statusTask == nil else { return }
        failure = nil
        let token = turn
        Task { [weak self] in
            _ = try? await self?.followHistory(for: token)
            await self?.decideEarlierTurns()
        }
    }

    private func confirmStop(sessionKey key: String?, runID run: String?, wasFollowed: Bool, token: Int) async {
        var isGoingOn = wasFollowed
        // A new chat stopped before `chat.started` has no session to name in an abort, so only its stream
        // is closed. The server may still finish that reply; the chat then appears in the list.
        if let key, run == nil, !wasFollowed, services.supports.sessionRunStatus, !isStatusRefused {
            // An abort that names no run stops whatever the chat runs, also a reply to another device that
            // this message was refused for. So only its stream is closed and the server is asked what runs;
            // a run that is going is shown with its own Stop.
            let answer = await askRun()
            guard token == turn else { return }
            switch answer {
            case .idle:
                _ = try? await followHistory(for: token)
            case .running(let named):
                isGoingOn = true
                followedRunID = named
                if named == nil { failure = ChatFailure(kind: .stopUnconfirmed, recovery: .stopAgain, requestID: statusRequestID) }
            case .unknown:
                failure = ChatFailure(kind: .stopUnconfirmed, recovery: .stopAgain, requestID: statusRequestID)
            case .refused:
                isStatusRefused = true
                await confirmStop(sessionKey: key, runID: nil, wasFollowed: false, token: token)
                return
            }
        } else if let key {
            do {
                _ = try await client.abortChat(
                    workspaceID: workspaceID, request: ChatAbortRequest(sessionKey: key, runID: run), tokens: tokens
                )
                guard token == turn else { return }
                _ = try? await followHistory(for: token)
            } catch {
                guard token == turn else { return }
                failure = ChatFailure(kind: .stopUnconfirmed, recovery: .stopAgain, requestID: LoadFailure(error).requestID)
            }
        }
        guard token == turn else { return }
        // Whether a run without a stream here really ended is the server's answer, asked for at once;
        // until then it stays shown.
        phase = isGoingOn && viewers > 0 ? .following : .idle
        if phase == .idle { keepUndecided() }
        onTurnEnded?(self)
        await decideEarlierTurns()
        guard token == turn else { return }
        followRunIfAny()
        await setup.turnEnded()
    }

    // MARK: Retry

    /// Acts on the failure shown. Only a message that provably was not taken is sent again.
    public func retry() {
        guard !isClosed, let failure else { return }
        // Reconcile may start while a history read is under way (it waits for that read);
        // every other recovery needs the chat to be idle.
        if case .reconcile = failure.recovery {
            guard phase == .idle || phase == .loadingHistory else { return }
        } else if failure.recovery == .stopAgain {
            guard phase == .idle || phase == .following else { return }
        } else {
            guard phase == .idle else { return }
        }
        switch failure.recovery {
        case .resend(let text):
            guard let id = lastTurnID else { return }
            if needsAIConsent {
                // Consent was withdrawn since: the message goes back to the person, and sending asks again.
                self.failure = nil
                giveBack(id)
                save()
                return
            }
            if let retryDate, services.now() < retryDate { return }
            self.failure = nil
            if turnFiles[id] == nil {
                start(text, files: [], media: [], replacing: id)
            } else {
                // The uploads went out with the refused message, so the files go up again, from the
                // composer. With something else being written there, the person decides when.
                let isFree = isComposerEmpty
                giveBack(id)
                save()
                if isFree { send() }
            }
        case .reconcile:
            self.failure = nil
            let requestID = failure.requestID
            let token = turn
            Task { [weak self] in await self?.reconcile(requestID: requestID, token: token) }
        case .stopAgain:
            guard let stoppedRunID else { return checkUnnamedStop() }
            self.failure = nil
            statusTask?.cancel()
            statusTask = nil
            requestStop(of: stoppedRunID, wasFollowed: phase == .following)
        case .reloadHistory:
            Task { [weak self] in
                _ = await self?.loadHistory()
                await self?.decideEarlierTurns()
            }
        case .none:
            break
        }
    }

    /// Messages of unknown outcome: history decides about each. The whole chat is read again, by a read
    /// that starts after this decision was asked for (a read already under way may predate the turn,
    /// so it is waited for, then history is read once more). A message counts as landed only if
    /// one of the person's stored messages after those known before the send has the same text and
    /// stands for no other sent message; then history shows it. Otherwise the text goes back to the
    /// person, and it is never sent again automatically. Until a read succeeds the decision stays pending (retry reads
    /// again), so the text is never lost and never offered for a second send by guesswork.
    ///
    /// Known limits, all resolved toward handing the text back: a message sent from another
    /// device in between counts only when its text matches; history past the read cap
    /// (`maximumHistoryPages` pages) or reset by compaction can hide a turn that did land, and
    /// then the person sees the text again and decides. A server turn id or
    /// idempotency key would replace this heuristic.
    ///
    /// Where the server can say whether a reply is running, it is asked first: a run still going means
    /// the turn landed or another one holds the chat, and the decision waits until it ended.
    ///
    /// A new chat that never learned its session key cannot be read back: it may already be in
    /// the chat list, so the person is sent there, and its text stays for them to copy or use.
    ///
    /// `token` is the latest turn when the decision was asked for. A send that starts meanwhile supersedes it: then
    /// nothing here touches the live turn's failure or the composer.
    private func reconcile(requestID: String?, token: Int) async {
        decisionsUnderWay += 1
        defer {
            decisionsUnderWay -= 1
            reconcilesFinished += 1
        }
        guard token == turn else { return }
        guard sessionKey != nil else {
            failure = ChatFailure(kind: .checkChats, recovery: .none, requestID: requestID)
            markUnnamed()
            awaitsEarlier = false
            save()
            onTurnEnded?(self)
            return
        }
        if services.supports.sessionRunStatus, !isStatusRefused {
            let answer = await askRun()
            guard token == turn else { return }
            switch answer {
            case .running(let run):
                decidesAfterRun = true
                undecidedRequestID = requestID
                // This turn's own run, when the server does not name the one that is going.
                followedRunID = run ?? runID
                phase = .following
                let task = Task { [weak self] in
                    guard let self else { return }
                    do { try await self.services.sleep(ChatRunBackoff.first) } catch { return }
                    guard self.owns(token) else { return }
                    await self.watchRun(for: token)
                }
                statusTask?.cancel()
                statusTask = task
                return
            case .unknown:
                leaveUndecided(requestID: requestID)
                return
            case .refused:
                isStatusRefused = true
            case .idle(let lastRun):
                tellEnding(lastRun)
            }
        }
        await decide(requestID: requestID, token: token)
    }

    /// History's answer to whether the messages landed.
    private func decide(requestID: String?, token: Int) async {
        decisionsUnderWay += 1
        defer { decisionsUnderWay -= 1 }
        if let pending = historyRead { _ = await join(pending) }
        guard token == turn else { return }
        // Reading settles what history holds.
        let read = await loadHistory()
        guard token == turn else { return }
        guard read else {
            let readID = failure?.kind == .historyUnavailable ? failure?.requestID : nil
            leaveUndecided(requestID: readID ?? requestID)
            return
        }
        giveBackUndecided()
    }

    /// Whether history holds this message: one more of its text, after those stored before it, than other
    /// messages account for.
    static func historyHolds(_ sent: SentTurn, in transcript: ChatTranscript) -> Bool {
        let kept = transcript.messages
            .filter { $0.role == .user && $0.delivery == .stored }
            .dropFirst(sent.messagesBefore)
            .compactMap { SentText.keptLength(of: sent.text, in: $0.content) }
        guard let shortest = kept.min() else { return false }
        // A shortened message stands as well for another one that differs only after the part kept.
        return kept.count > sent.sameTextSent + sent.commonStarts.filter { $0 >= shortest }.count
    }

    /// Closing the failure of a message that did not go out gives the message back. Closing that of an
    /// unknown outcome lets the person write on; the message stays kept and marked in the chat, and the
    /// next read of the history decides it.
    public func dismissFailure() {
        let closed = failure?.recovery
        failure = nil
        retryDate = nil
        guard !isClosed else { return }
        switch closed {
        case .resend:
            if let lastTurnID { giveBack(lastTurnID) }
            save()
        case .reconcile:
            awaitsEarlier = false
            setup.handOverNext()
            return
        case .some(.none):
            liftDecided()
        case .stopAgain, .reloadHistory, nil:
            setup.handOverNext()
            return
        }
        // The notice was about the message sent last; those before it are looked up now. A card's
        // answer that waited for the notice to close goes after that.
        Task { [weak self] in
            await self?.decideEarlierTurns()
            self?.setup.handOverNext()
        }
    }

    /// Ends this conversation's work (workspace switch, sign-out). The relay aborts a run whose
    /// client went away.
    func shutdown() {
        isClosed = true
        flushDeltas()
        turn += 1
        streamTask?.cancel()
        streamTask = nil
        statusTask?.cancel()
        statusTask = nil
        if phase == .streaming { transcript.endTurn(stopped: true) }
        phase = .idle
        decidesAfterRun = false
        setup.close()
        turns = []
        turnFiles = [:]
        uploads = [:]
        tray = ChatAttachmentTray()
    }

    func update(from session: ChatSessionSummary) {
        title = session.title
        agentKey = session.agentKey
    }
}

private extension SentTurn {
    /// The chat also has, or will have, this other message.
    mutating func noteOther(_ other: String) {
        if SentText.isSame(text, other) {
            sameTextSent += 1
        } else {
            let common = SentText.commonLength(text, other)
            if common > 0 { commonStarts.append(common) }
        }
    }
}
