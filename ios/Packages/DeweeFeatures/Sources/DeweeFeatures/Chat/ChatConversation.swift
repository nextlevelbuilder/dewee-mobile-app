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
/// A message being sent is kept beside the draft until its outcome is known, so the end of the app or
/// a workspace switch meanwhile loses nothing: the next conversation of the same chat gives it back, or
/// lets history decide about it. It never sends it again by itself.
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
    /// the decision on a message sent before the app or the workspace was closed.
    public var canSend: Bool {
        !isClosed && phase == .idle && historyLoaded && earlierTurn == nil && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isRunning: Bool {
        switch phase {
        case .uploading, .streaming, .following, .stopping: return true
        case .idle, .loadingHistory: return false
        }
    }

    /// Called once a new chat receives its session key, so the list can show it.
    @ObservationIgnored var onSessionStarted: (@MainActor (ChatConversation) -> Void)?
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
    /// The files of the turn sent last, kept in memory until it finished so they can be handed back
    /// with its text.
    @ObservationIgnored private var turnFiles: [ChatDraftAttachment] = []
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
    /// A turn of unknown outcome whose run is still going: decided once it ended.
    @ObservationIgnored private var undecidedTurn: (text: String, requestID: String?)?
    /// A message sent before the app or the workspace was closed; nothing is sent before it is decided.
    private var earlierTurn: SentTurn?
    /// How many looks at the outcome of a turn are under way, so a second one never joins them.
    @ObservationIgnored private var decisionsUnderWay = 0
    /// How many screens show this chat.
    @ObservationIgnored private var viewers = 0
    /// The turn that was replying when the app came back: if its stream turns out to be cut, its
    /// outcome is looked up without being asked.
    @ObservationIgnored private var turnAtReturn: Int?
    /// The person's messages in this chat before the current turn (stored, or sent from here
    /// and accepted), so a later full read can tell whether this turn's message landed.
    @ObservationIgnored private var userMessagesBeforeTurn = 0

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
        if let sent = services.drafts.sentTurn(for: key) { resume(sent) }
    }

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
        await decideEarlierTurn()
        followRunIfAny()
    }

    /// The chat left the screen: its state is no longer asked for. A reply streaming to this device
    /// goes on.
    public func leave() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        statusTask?.cancel()
        statusTask = nil
        guard phase == .following else { return }
        phase = .idle
        keepUndecidedTurn()
    }

    /// The app came back to the foreground.
    func catchUp() {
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
                    await self?.decideEarlierTurn()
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

    // MARK: A message sent before the app or the workspace was closed

    /// Takes up a message whose outcome was not known when this chat was last open.
    private func resume(_ sent: SentTurn) {
        if sent.neverLeft {
            settleTurn(draft: joined(sent.text))
        } else if sessionKey == nil {
            // Its chat was never named, so it cannot be read back; the words stay readable here.
            showUnconfirmed(sent.text)
            failure = ChatFailure(kind: .checkChats, recovery: .none, requestID: nil)
            settleTurn()
        } else {
            earlierTurn = sent
            userMessagesBeforeTurn = sent.messagesBefore
        }
    }

    /// Decides that message once the whole chat has been read.
    private func decideEarlierTurn() async {
        guard let earlier = earlierTurn, historyLoaded, phase == .idle, decisionsUnderWay == 0, !isClosed else { return }
        if Self.historyHolds(earlier.text, in: transcript, after: userMessagesBeforeTurn) { return settleTurn() }
        transcript.dropUnconfirmedTurn()
        showUnconfirmed(earlier.text)
        await reconcile(earlier.text, requestID: nil, token: turn)
    }

    private func showUnconfirmed(_ text: String) {
        transcript.beginTurn(text)
        transcript.endTurn(stopped: false)
    }

    /// The outcome of the message sent last is known, or the person let it go, so its copy goes, in the
    /// same write that saves the composer text from then on.
    private func settleTurn(draft text: String? = nil) {
        guard !isClosed else { return }
        earlierTurn = nil
        if let text { draftText = text }
        services.drafts.endTurn(for: draftKey, draft: draftText)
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
            if phase != .streaming, phase != .stopping { transcript = fresh }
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
    /// turn started are not applied. Returns whether they held a new user message.
    @discardableResult
    private func followHistory(for token: Int) async throws -> Bool {
        guard let sessionKey else { return false }
        var landed = false
        var paging = ChatHistoryPaging(from: transcript.nextCursor)
        for _ in 0..<Self.maximumHistoryPages {
            let page = try await client.chatHistory(
                workspaceID: workspaceID,
                request: ChatHistoryRequest(sessionKey: sessionKey, cursor: paging.cursor, limit: Self.historyPageLimit),
                tokens: tokens
            )
            guard token == turn else { return false }
            if transcript.applyHistory(page) { landed = true }
            guard paging.advance(past: page) else { break }
        }
        historyLoaded = true
        return landed
    }

    // MARK: Run status

    /// Starts asking whether a reply is running here, on a server that can say. While one is, the
    /// chat shows it, and once it ended its answer is read from history. Nothing is sent.
    func followRunIfAny() {
        guard viewers > 0 || undecidedTurn != nil, services.supports.sessionRunStatus, !isStatusRefused,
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
                phase = .following
                // Another run is going, so the one that was to be stopped is over. When that one never had
                // a name, nothing tells it from this one, so the run is shown with its own Stop instead.
                if failure?.recovery == .stopAgain, let runID, stoppedRunID != runID { failure = nil }
                if let runID, let previous, previous != runID {
                    // Another run took over, so the one before has its answer stored.
                    _ = try? await followHistory(for: token)
                    guard owns(token) else { return }
                }
            case .idle:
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
        do {
            return ChatRunAnswer(try await client.sessionStatus(workspaceID: workspaceID, sessionKey: sessionKey, tokens: tokens))
        } catch {
            return ChatRunAnswer(error)
        }
    }

    /// No run is going any more (or the server stopped saying): history has the outcome.
    private func runEnded(_ token: Int) async {
        statusTask = nil
        followedRunID = nil
        let wasShown = phase == .following || phase == .stopping
        if wasShown { phase = .idle }
        if failure?.recovery == .stopAgain { failure = nil }
        if let undecided = undecidedTurn {
            undecidedTurn = nil
            await decide(undecided.text, requestID: undecided.requestID, token: token)
        } else if wasShown {
            _ = try? await followHistory(for: token)
            onTurnEnded?(self)
            await decideEarlierTurn()
        }
    }

    /// An undecided turn whose run is no longer watched stays undecided, never forgotten.
    private func keepUndecidedTurn() {
        guard let undecided = undecidedTurn else { return }
        undecidedTurn = nil
        failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(undecided.text), requestID: undecided.requestID)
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

    private var isComposerEmpty: Bool {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && tray.isEmpty
    }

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
        other.draft = draftText
        _ = other.tray.add(tray.takeAll())
        draft = ""
    }

    /// Returns a message that did not go out to the composer. What the person wrote since stays,
    /// after it.
    private func handBack(_ text: String) {
        settleTurn(draft: joined(text))
        attachmentProblems += tray.add(turnFiles)
        turnFiles = []
    }

    private func joined(_ text: String) -> String {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text : "\(text)\n\n\(draftText)"
    }

    // MARK: Sending

    public func send() {
        guard canSend, !needsAIConsent else { return }
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = nil
        attachmentProblems = []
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
        undecidedTurn = nil
        retryDate = nil
        self.phase = phase
    }

    private func start(_ text: String, files: [ChatDraftAttachment], media: [ChatMediaUpload]) {
        // A new chat waiting for its session key keeps its draft in its own slot (its local id)
        // until `adopt` moves it under the Gateway's key.
        userMessagesBeforeTurn = transcript.messages.filter { $0.role == .user && $0.delivery != .notConfirmed }.count
        // Kept before anything is sent, in the same write that empties the composer. Files are not kept.
        services.drafts.beginTurn(
            SentTurn(text: text, messagesBefore: userMessagesBeforeTurn), for: draftKey, draft: draftText)
        transcript.beginTurn(text, attachments: files.map(\.sent))
        turnFiles = files
        beginWork(.streaming)
        runID = nil
        let token = turn
        let request = ChatTurnRequest(
            message: text, sessionKey: sessionKey, agentKey: sessionKey == nil ? newChatAgentKey : nil, media: media)
        streamTask = Task { [weak self] in
            await self?.run(request, token: token)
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
                    if sessionKey == nil, let key, !key.isEmpty { adopt(sessionKey: key) }
                case .messageDelta(let delta) where update.files.isEmpty:
                    buffer(delta, for: token)
                case .messageDelta:
                    flushDeltas()
                    transcript.apply(update)
                case .messageCompleted:
                    flushDeltas()
                    transcript.apply(update)
                    await finishTurn(token)
                case .error(let frame):
                    flushDeltas()
                    transcript.endTurn(stopped: false)
                    end(with: ChatFailure.from(frame: frame, turnText: text, requestID: handle.requestID))
                case .stopped:
                    flushDeltas()
                    transcript.endTurn(stopped: true)
                    end(with: ChatFailure(kind: .accessEnded, recovery: .none, requestID: handle.requestID))
                case .thinkingDelta, .unknown, .malformed:
                    break
                }
            }
            guard owns(token) else { return }
            if phase == .streaming {
                // The events ended without a terminal frame the client could read.
                flushDeltas()
                transcript.endTurn(stopped: false)
                end(with: ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: requestID))
            }
        } catch {
            guard owns(token), !(error is CancellationError) else { return }
            flushDeltas()
            transcript.endTurn(stopped: false)
            // Once the stream opened, the Gateway accepted the turn: its outcome must be reconciled.
            // Before that, a failure that may have reached the Gateway is reconciled as well.
            let mayHaveLanded = requestID != nil || ChatFailure.streamOpenMayHaveLanded(error)
            end(with: ChatFailure.from(error, turnText: text, mayHaveLanded: mayHaveLanded))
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
        sessionKey = key
        let keyed = ChatDraftStore.key(workspaceID: workspaceID, chat: key)
        // The slot is this chat's own, so the draft and the sent message move with it.
        services.drafts.moveDraft(from: draftKey, to: keyed)
        draftKey = keyed
        onSessionStarted?(self)
    }

    private func finishTurn(_ token: Int) async {
        phase = .idle
        streamTask = nil
        turnFiles = []
        settleTurn()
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
        switch failure.recovery {
        case .resend:
            if var sent = services.drafts.sentTurn(for: draftKey) {
                sent.neverLeft = true
                services.drafts.beginTurn(sent, for: draftKey, draft: draftText)
            }
        case .reconcile: break // Kept until history decides.
        case .stopAgain, .reloadHistory, .none: settleTurn()
        }
        retryDate = failure.retryAfterSeconds.map { services.now().addingTimeInterval(TimeInterval($0)) }
        if failure.kind == .replyInProgress, case .resend(let text) = failure.recovery {
            // The server took nothing: the message waits in the composer while the other reply runs.
            transcript.dropUnconfirmedTurn()
            handBack(text)
            self.failure = ChatFailure(kind: .replyInProgress, recovery: .none, requestID: failure.requestID)
            followRunIfAny()
        } else if hasUndecidedFailure, services.supports.sessionRunStatus || turnAtReturn == turn {
            // Cut off, but maybe still running, or cut while the app was away: look it up at once.
            retry()
        }
        onTurnEnded?(self)
    }

    // MARK: Stop

    /// Stops this chat's upload or reply, and only this one.
    public func stop() {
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
            turnFiles = []
            settleTurn()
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

    private func confirmStop(sessionKey key: String?, runID run: String?, wasFollowed: Bool, token: Int) async {
        // A new chat stopped before `chat.started` has no session yet: closing the stream is the
        // stop (the relay aborts a run whose client went away before it started).
        if let key {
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
        phase = wasFollowed && viewers > 0 ? .following : .idle
        if phase == .idle { keepUndecidedTurn() }
        onTurnEnded?(self)
        followRunIfAny()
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
            if needsAIConsent {
                // Consent was withdrawn since: the message goes back to the composer, and sending
                // asks again.
                self.failure = nil
                transcript.dropUnconfirmedTurn()
                handBack(text)
                return
            }
            if let retryDate, services.now() < retryDate { return }
            self.failure = nil
            transcript.dropUnconfirmedTurn()
            if turnFiles.isEmpty {
                start(text, files: [], media: [])
            } else {
                // The uploads went out with the refused message, so the files go up again, from the
                // composer. With something else being written there, the person decides when.
                let isFree = isComposerEmpty
                handBack(text)
                if isFree { send() }
            }
        case .reconcile(let text):
            self.failure = nil
            let requestID = failure.requestID
            let token = turn
            Task { [weak self] in await self?.reconcile(text, requestID: requestID, token: token) }
        case .stopAgain:
            self.failure = nil
            statusTask?.cancel()
            statusTask = nil
            requestStop(of: stoppedRunID, wasFollowed: phase == .following)
        case .reloadHistory:
            Task { [weak self] in
                _ = await self?.loadHistory()
                await self?.decideEarlierTurn()
            }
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
    /// Where the server can say whether a reply is running, it is asked first: a run still going means
    /// the turn landed or another one holds the chat, and the decision waits until it ended.
    ///
    /// A new chat that never learned its session key cannot be read back: it may already be in
    /// the chat list, so the person is sent there instead of being invited to send it twice.
    ///
    /// `token` is the turn the decision is for. A send that starts meanwhile supersedes it: then
    /// nothing here touches the live turn's failure or the composer.
    private func reconcile(_ text: String, requestID: String?, token: Int) async {
        decisionsUnderWay += 1
        defer {
            decisionsUnderWay -= 1
            reconcilesFinished += 1
        }
        guard token == turn else { return }
        guard sessionKey != nil else {
            failure = ChatFailure(kind: .checkChats, recovery: .none, requestID: requestID)
            settleTurn()
            onTurnEnded?(self)
            return
        }
        if services.supports.sessionRunStatus, !isStatusRefused {
            let answer = await askRun()
            guard token == turn else { return }
            switch answer {
            case .running(let run):
                undecidedTurn = (text, requestID)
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
                failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: requestID)
                return
            case .refused:
                isStatusRefused = true
            case .idle:
                break
            }
        }
        await decide(text, requestID: requestID, token: token)
    }

    /// History's answer to whether the turn landed.
    private func decide(_ text: String, requestID: String?, token: Int) async {
        decisionsUnderWay += 1
        defer { decisionsUnderWay -= 1 }
        if let pending = historyRead { _ = await join(pending) }
        guard token == turn else { return }
        let read = await loadHistory()
        guard token == turn else { return }
        guard read else {
            let readID = failure?.kind == .historyUnavailable ? failure?.requestID : nil
            failure = ChatFailure(kind: .unknownOutcome, recovery: .reconcile(text), requestID: readID ?? requestID)
            return
        }
        if Self.historyHolds(text, in: transcript, after: userMessagesBeforeTurn) {
            turnFiles = []
            settleTurn()
        } else {
            handBack(text)
        }
    }

    /// Whether a stored user message after the first `known` ones carries `text`.
    static func historyHolds(_ text: String, in transcript: ChatTranscript, after known: Int) -> Bool {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return transcript.messages
            .filter { $0.role == .user && $0.delivery == .stored }
            .dropFirst(known)
            .contains { $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == wanted }
    }

    /// Letting go of a message that did not go out, or whose outcome is unknown, lets go of its copy; it
    /// stays marked in the chat.
    public func dismissFailure() {
        switch failure?.recovery {
        case .resend, .reconcile: settleTurn()
        case .stopAgain, .reloadHistory, .some(.none), nil: break
        }
        failure = nil
        retryDate = nil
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
        undecidedTurn = nil
        turnFiles = []
        uploads = [:]
        tray = ChatAttachmentTray()
    }

    func update(from session: ChatSessionSummary) {
        title = session.title
        agentKey = session.agentKey
    }
}
