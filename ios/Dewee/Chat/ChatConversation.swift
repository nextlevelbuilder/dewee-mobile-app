import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// One chat: its messages, draft, progress and cancellation.
///
/// Every conversation owns its own stream task, run id and draft, so opening chat B while A is
/// replying leaves A untouched, and stopping B cancels and aborts only B's run (by B's own
/// `session_key` and `run_id`). The stream is owned here, not by a view, because the relay aborts a
/// run when its client disconnects: leaving the screen must not stop the reply.
@MainActor
@Observable
final class ChatConversation: Identifiable {
    enum Phase: Equatable {
        case idle
        case loadingHistory
        case streaming
        case stopping
    }

    /// Stable local id (navigation, list identity); the session key arrives later for a new chat.
    let id: String
    let workspaceID: String
    private(set) var sessionKey: String?
    private(set) var title: String
    private(set) var transcript = ChatTranscript()
    private(set) var phase: Phase = .idle
    private(set) var failure: ChatFailure?
    private(set) var historyLoaded = false
    private(set) var draftText: String

    /// The composer text, written through to the draft store on every change.
    var draft: String {
        get { draftText }
        set {
            draftText = newValue
            drafts.setDraft(newValue, for: draftKey)
        }
    }

    /// Sending waits for the chat's history, so the outcome of a dropped turn can be decided.
    var canSend: Bool {
        phase == .idle && historyLoaded && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isRunning: Bool { phase == .streaming || phase == .stopping }

    /// Called once a new chat receives its session key, so the list can show it.
    @ObservationIgnored var onSessionStarted: (@MainActor (ChatConversation) -> Void)?
    /// Called when a reply finished or stopped, so the list can refresh titles and times.
    @ObservationIgnored var onTurnEnded: (@MainActor (ChatConversation) -> Void)?
    /// The person's AI consent answers; set by the store that opens this chat.
    @ObservationIgnored var consent: AIConsentStore?

    /// Whether the person still has to agree, in this workspace, that what they type is sent to
    /// the AI model. Until then nothing is sent. Without a consent store nothing is sent either.
    var needsAIConsent: Bool {
        !(consent?.isAllowed(workspaceID: workspaceID) ?? false)
    }

    /// The agent a new chat was started with. Once the chat has its session key, that key decides.
    let newChatAgentKey: String?

    private let client: RelayClient
    private let tokens: AccessTokenProviding
    private let drafts: ChatDraftStore
    @ObservationIgnored private var draftKey: String
    @ObservationIgnored private var runID: String?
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
    /// The person's messages in this chat before the current turn (stored, or sent from here
    /// and accepted), so a later full read can tell whether this turn's message landed.
    @ObservationIgnored private var userMessagesBeforeTurn = 0

    /// History pages read in one go when a chat opens, at the relay's maximum page size.
    static let historyPageLimit = 200
    static let maximumHistoryPages = 20

    /// - Parameters:
    ///   - agentKey: the agent a new chat talks to; nil lets the workspace choose.
    ///   - localID: the local id of a new chat whose draft was kept from an earlier run, which also
    ///     names its agent; nil starts a fresh one.
    init(
        workspaceID: String, sessionKey: String?, title: String,
        client: RelayClient, tokens: AccessTokenProviding, drafts: ChatDraftStore,
        agentKey: String? = nil, localID: String? = nil
    ) {
        let id = sessionKey ?? localID ?? Self.newLocalID(agentKey: agentKey)
        self.id = id
        newChatAgentKey = sessionKey == nil ? Self.agentKey(ofNewChat: id) : nil
        self.workspaceID = workspaceID
        self.sessionKey = sessionKey
        self.title = title
        self.client = client
        self.tokens = tokens
        self.drafts = drafts
        // A new chat keeps its draft under its own local id, so two new chats waiting for their
        // session keys never write over each other, and a relaunch finds each one.
        let key = ChatDraftStore.key(workspaceID: workspaceID, chat: sessionKey ?? id)
        draftKey = key
        draftText = drafts.draft(for: key)
        historyLoaded = sessionKey == nil
    }

    /// Local ids of new chats start with this, so their kept drafts can be found after relaunch.
    static let newChatPrefix = "new-"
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

    /// True for a new chat nothing was sent from yet.
    var isUnstartedNewChat: Bool { sessionKey == nil && transcript.messages.isEmpty && !isRunning }

    // MARK: History

    /// Reads the whole chat from the start, page by page. A read already under way is joined, not
    /// repeated. Returns whether a read succeeded; false when it failed or could not start
    /// (no session key yet, or a reply is running).
    @discardableResult
    func loadHistory() async -> Bool {
        if let historyRead { return await join(historyRead) }
        guard sessionKey != nil, phase == .idle else { return false }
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
        phase = .loadingHistory
        defer { if phase == .loadingHistory { phase = .idle } }
        do {
            var fresh = ChatTranscript()
            var cursor: String?
            for _ in 0..<Self.maximumHistoryPages {
                let page = try await client.chatHistory(
                    workspaceID: workspaceID,
                    request: ChatHistoryRequest(sessionKey: sessionKey, cursor: cursor, limit: Self.historyPageLimit),
                    tokens: tokens
                )
                fresh.applyHistory(page)
                if Self.isLastPage(page, requested: cursor) { break }
                cursor = page.nextCursor
            }
            if !isRunning { transcript = fresh }
            historyLoaded = true
            if failure?.recovery == .reloadHistory { failure = nil }
            return true
        } catch is CancellationError {
            return false
        } catch {
            failure = ChatFailure(kind: .historyUnavailable, recovery: .reloadHistory, requestID: (error as? RelayError)?.requestID)
            return false
        }
    }

    /// Reads what arrived after the last page, for turn `token`. Pages that arrive after a newer
    /// turn started are not applied. Returns whether they held a new user message.
    @discardableResult
    private func followHistory(for token: Int) async throws -> Bool {
        guard let sessionKey else { return false }
        var landed = false
        var cursor = transcript.nextCursor
        for _ in 0..<Self.maximumHistoryPages {
            let page = try await client.chatHistory(
                workspaceID: workspaceID,
                request: ChatHistoryRequest(sessionKey: sessionKey, cursor: cursor, limit: Self.historyPageLimit),
                tokens: tokens
            )
            guard token == turn else { return false }
            if transcript.applyHistory(page) { landed = true }
            if Self.isLastPage(page, requested: cursor) { break }
            cursor = page.nextCursor
        }
        historyLoaded = true
        return landed
    }

    /// The cursors count stored messages, so a page that advanced by fewer than the limit (or
    /// not at all) reached the end of the chat.
    static func isLastPage(_ page: ChatHistoryPage, requested: String?) -> Bool {
        guard page.nextCursor != page.cursor, page.nextCursor != requested,
              let from = Int(page.cursor), let to = Int(page.nextCursor) else { return true }
        return to - from < historyPageLimit
    }

    // MARK: Sending

    func send() {
        guard canSend, !needsAIConsent else { return }
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        failure = nil
        start(text)
    }

    /// Records the person's yes for this workspace, then sends the draft.
    func allowAIAndSend() {
        consent?.setAllowed(true, workspaceID: workspaceID)
        send()
    }

    private func start(_ text: String) {
        // A new chat waiting for its session key keeps its draft in its own slot (its local id)
        // until `adopt` moves it under the Gateway's key.
        userMessagesBeforeTurn = transcript.messages.filter { $0.role == .user && $0.delivery != .notConfirmed }.count
        transcript.beginTurn(text)
        phase = .streaming
        runID = nil
        turn += 1
        let token = turn
        streamTask = Task { [weak self] in
            await self?.run(text, token: token)
        }
    }

    /// Whether turn `token` still owns this chat's state.
    private func owns(_ token: Int) -> Bool { token == turn && !Task.isCancelled }

    private func run(_ text: String, token: Int) async {
        var requestID: String?
        do {
            let handle = try await client.openChatStream(
                workspaceID: workspaceID,
                body: ChatTurnRequest(
                    message: text, sessionKey: sessionKey, agentKey: sessionKey == nil ? newChatAgentKey : nil),
                tokens: tokens
            )
            requestID = handle.requestID
            for try await event in handle.events {
                guard owns(token) else { return }
                switch event {
                case .started(let runID, let key):
                    self.runID = runID
                    if sessionKey == nil, let key, !key.isEmpty { adopt(sessionKey: key) }
                case .messageDelta, .messageCompleted:
                    transcript.apply(event)
                    if case .messageCompleted = event { await finishTurn(token) }
                case .error(let frame):
                    transcript.endTurn(stopped: false)
                    end(with: ChatFailure.from(frame: frame, turnText: text, requestID: handle.requestID))
                case .stopped:
                    transcript.endTurn(stopped: true)
                    end(with: ChatFailure(kind: .accessEnded, recovery: .none, requestID: handle.requestID))
                case .thinkingDelta, .unknown, .malformed:
                    break
                }
            }
            guard owns(token) else { return }
            if phase == .streaming {
                // The events ended without a terminal frame the client could read.
                transcript.endTurn(stopped: false)
                end(with: ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: requestID))
            }
        } catch {
            guard owns(token), !(error is CancellationError) else { return }
            transcript.endTurn(stopped: false)
            // Once the stream opened, the Gateway accepted the turn: its outcome must be reconciled.
            // Before that, a failure that may have reached the Gateway is reconciled as well.
            let mayHaveLanded = requestID != nil || ChatFailure.streamOpenMayHaveLanded(error)
            end(with: ChatFailure.from(error, turnText: text, mayHaveLanded: mayHaveLanded))
        }
    }

    private func adopt(sessionKey key: String) {
        sessionKey = key
        let keyed = ChatDraftStore.key(workspaceID: workspaceID, chat: key)
        // The slot is this chat's own, so the whole draft moves with it.
        drafts.moveDraft(from: draftKey, to: keyed)
        draftKey = keyed
        onSessionStarted?(self)
    }

    private func finishTurn(_ token: Int) async {
        phase = .idle
        streamTask = nil
        onTurnEnded?(self)
        // Read the stored turn back so ids are the Gateway's and nothing shows twice. If the read
        // fails, the reply stays as sent from this device; if a new turn starts meanwhile, the
        // read is dropped rather than trimming that turn.
        _ = try? await followHistory(for: token)
    }

    private func end(with failure: ChatFailure) {
        self.failure = failure
        phase = .idle
        streamTask = nil
        onTurnEnded?(self)
    }

    // MARK: Stop

    /// Stops this chat's reply, and only this one.
    func stop() {
        guard phase == .streaming else { return }
        phase = .stopping
        let key = sessionKey
        let run = runID
        let token = turn
        streamTask?.cancel()
        streamTask = nil
        transcript.endTurn(stopped: true)
        Task { [weak self] in
            await self?.confirmStop(sessionKey: key, runID: run, token: token)
        }
    }

    private func confirmStop(sessionKey key: String?, runID run: String?, token: Int) async {
        defer {
            phase = .idle
            onTurnEnded?(self)
        }
        // A new chat stopped before `chat.started` has no session yet: closing the stream is the
        // stop (the relay aborts a run whose client went away before it started).
        guard let key else { return }
        do {
            _ = try await client.abortChat(
                workspaceID: workspaceID, request: ChatAbortRequest(sessionKey: key, runID: run), tokens: tokens
            )
            _ = try? await followHistory(for: token)
        } catch {
            failure = ChatFailure(kind: .stopUnconfirmed, recovery: .stopAgain, requestID: (error as? RelayError)?.requestID)
        }
    }

    // MARK: Retry

    func retry() {
        guard let failure else { return }
        // Reconcile may start while a history read is under way (it waits for that read);
        // every other recovery needs the chat to be idle.
        if case .reconcile = failure.recovery {
            guard phase == .idle || phase == .loadingHistory else { return }
        } else {
            guard phase == .idle else { return }
        }
        switch failure.recovery {
        case .resend(let text):
            self.failure = nil
            transcript.dropUnconfirmedTurn()
            if needsAIConsent {
                // Consent was withdrawn since: the text goes back to the composer, and sending
                // asks again.
                if draftText.isEmpty { draft = text }
                return
            }
            start(text)
        case .reconcile(let text):
            self.failure = nil
            let requestID = failure.requestID
            let token = turn
            Task { [weak self] in await self?.reconcile(text, requestID: requestID, token: token) }
        case .stopAgain:
            self.failure = nil
            phase = .stopping
            let key = sessionKey
            let token = turn
            Task { [weak self] in await self?.confirmStop(sessionKey: key, runID: nil, token: token) }
        case .reloadHistory:
            Task { [weak self] in _ = await self?.loadHistory() }
        case .none:
            break
        }
    }

    /// A turn of unknown outcome: history decides. The whole chat is read again, by a read that
    /// starts after this decision was asked for (a read already under way may predate the turn,
    /// so it is waited for, then history is read once more). The turn counts as landed only if
    /// one of the person's stored messages after those known before the send has the same text;
    /// then history shows it. Otherwise the text goes back into the composer, and it is never
    /// sent again automatically. Until a read succeeds the decision stays pending (retry reads
    /// again), so the text is never lost and never offered for a second send by guesswork.
    ///
    /// Known limits, all resolved toward handing the text back: a message sent from another
    /// device in between counts only when its text matches; history past the read cap
    /// (`maximumHistoryPages` pages) or reset by compaction can hide a turn that did land, and
    /// then the person sees the text in the composer and decides. A server turn id or
    /// idempotency key would replace this heuristic.
    ///
    /// A new chat that never learned its session key cannot be read back: it may already be in
    /// the chat list, so the person is sent there instead of being invited to send it twice.
    ///
    /// `token` is the turn the decision is for. A send that starts meanwhile supersedes it: then
    /// nothing here touches the live turn's failure or the composer.
    private func reconcile(_ text: String, requestID: String?, token: Int) async {
        defer { reconcilesFinished += 1 }
        guard token == turn else { return }
        guard sessionKey != nil else {
            failure = ChatFailure(kind: .checkChats, recovery: .none, requestID: requestID)
            onTurnEnded?(self)
            return
        }
        if let pending = historyRead { _ = await join(pending) }
        guard token == turn else { return }
        let read = await loadHistory()
        guard token == turn else { return }
        guard read else {
            let readID = failure?.kind == .historyUnavailable ? failure?.requestID : nil
            failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: readID ?? requestID)
            return
        }
        if !Self.historyHolds(text, in: transcript, after: userMessagesBeforeTurn), draftText.isEmpty { draft = text }
    }

    /// Whether a stored user message after the first `known` ones carries `text`.
    static func historyHolds(_ text: String, in transcript: ChatTranscript, after known: Int) -> Bool {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return transcript.messages
            .filter { $0.role == .user && $0.delivery == .stored }
            .dropFirst(known)
            .contains { $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == wanted }
    }

    func dismissFailure() {
        failure = nil
    }

    /// Ends this conversation's work (workspace switch, sign-out). The relay aborts a run whose
    /// client went away.
    func shutdown() {
        turn += 1
        streamTask?.cancel()
        streamTask = nil
        if phase == .streaming { transcript.endTurn(stopped: true) }
        phase = .idle
    }

    func updateTitle(_ newTitle: String) {
        title = newTitle
    }
}
