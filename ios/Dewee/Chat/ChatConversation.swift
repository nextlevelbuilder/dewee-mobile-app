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

    private let client: RelayClient
    private let tokens: AccessTokenProviding
    private let drafts: ChatDraftStore
    @ObservationIgnored private var draftKey: String
    @ObservationIgnored private var runID: String?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// Counts turns. A run, and the history read after it, act only while their turn is still
    /// the latest, so a superseded run can never end, mark or trim a newer turn.
    @ObservationIgnored private var turn = 0
    /// The person's messages in this chat before the current turn (stored, or sent from here
    /// and accepted), so a later full read can tell whether this turn's message landed.
    @ObservationIgnored private var userMessagesBeforeTurn = 0

    /// History pages read in one go when a chat opens, at the relay's maximum page size.
    static let historyPageLimit = 200
    static let maximumHistoryPages = 20

    init(
        workspaceID: String, sessionKey: String?, title: String,
        client: RelayClient, tokens: AccessTokenProviding, drafts: ChatDraftStore
    ) {
        id = sessionKey ?? "new-\(UUID().uuidString)"
        self.workspaceID = workspaceID
        self.sessionKey = sessionKey
        self.title = title
        self.client = client
        self.tokens = tokens
        self.drafts = drafts
        let key = ChatDraftStore.key(workspaceID: workspaceID, chat: sessionKey ?? Self.newChatDraftName)
        draftKey = key
        draftText = drafts.draft(for: key)
        historyLoaded = sessionKey == nil
    }

    /// The draft slot of the one unsent new chat per workspace, so it survives relaunch too.
    static let newChatDraftName = "new"

    /// True for a new chat nothing was sent from yet.
    var isUnstartedNewChat: Bool { sessionKey == nil && transcript.messages.isEmpty && !isRunning }

    // MARK: History

    /// Reads the whole chat from the start, page by page.
    func loadHistory() async {
        guard let sessionKey, phase == .idle else { return }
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
        } catch is CancellationError {
            return
        } catch {
            failure = ChatFailure(kind: .historyUnavailable, recovery: .reloadHistory, requestID: (error as? RelayError)?.requestID)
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
        // A new chat waiting for its session key keeps its draft in the workspace's "new" slot,
        // the one slot a relaunch looks in, until `adopt` moves it under the Gateway's key.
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
                body: ChatTurnRequest(message: text, sessionKey: sessionKey),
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
            end(with: ChatFailure.from(error, turnText: text, mayHaveLanded: requestID != nil))
        }
    }

    private func adopt(sessionKey key: String) {
        sessionKey = key
        let keyed = ChatDraftStore.key(workspaceID: workspaceID, chat: key)
        // Move only this chat's own text: the "new" slot may since hold another new chat's draft.
        if !draftText.isEmpty, drafts.draft(for: draftKey) == draftText {
            drafts.setDraft("", for: draftKey)
        }
        draftKey = keyed
        drafts.setDraft(draftText, for: keyed)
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
        guard let failure, phase == .idle else { return }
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
            Task { [weak self] in await self?.reconcile(text, requestID: requestID) }
        case .stopAgain:
            self.failure = nil
            phase = .stopping
            let key = sessionKey
            let token = turn
            Task { [weak self] in await self?.confirmStop(sessionKey: key, runID: nil, token: token) }
        case .reloadHistory:
            Task { [weak self] in await self?.loadHistory() }
        case .none:
            break
        }
    }

    /// A turn of unknown outcome: history decides. The whole chat is read again and the turn
    /// counts as landed only if history now holds more of the person's messages than were
    /// known before it was sent; then history shows it. Otherwise the text goes back into the
    /// composer. Until a read succeeds the decision stays pending (retry reads again), so the
    /// text is never lost and never offered for a second send by guesswork.
    ///
    /// A new chat that never learned its session key cannot be read back: it may already be in
    /// the chat list, so the person is sent there instead of being invited to send it twice.
    private func reconcile(_ text: String, requestID: String?) async {
        guard sessionKey != nil else {
            failure = ChatFailure(kind: .checkChats, recovery: .none, requestID: requestID)
            onTurnEnded?(self)
            return
        }
        await loadHistory()
        if failure?.kind == .historyUnavailable {
            failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: failure?.requestID ?? requestID)
            return
        }
        let stored = transcript.messages.filter { $0.role == .user && $0.delivery == .stored }.count
        if stored <= userMessagesBeforeTurn, draftText.isEmpty { draft = text }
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
