import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Why an answer to a card was not taken.
public enum SetupAnswerProblem: Equatable, Sendable {
    /// The card changed or is being answered elsewhere; it was read again.
    case changed
    /// The server does not let this person answer it.
    case forbidden
    /// The sign-in lacks the permission: signing in again asks for it.
    case signInAgain
    case gone
    /// Answering in the app is off for this workspace.
    case off
    /// Nothing was sent.
    case offline
    case signedOut
    case rateLimited
    case tooLong
    case refused
    /// A file could not be uploaded, so no answer was sent.
    case file(ChatAttachmentProblem)
}

/// How the last answer to a card is going; absent once nothing is left to say.
public enum SetupAnswerState: Equatable, Sendable {
    case sending
    /// The card is being read before anything is said about the answer.
    case checking
    /// Whether the answer was taken is not known, and the card is still open.
    case unconfirmed
    /// Whether the answer was taken is not known, and the card could not be read.
    case unverified
    case problem(SetupAnswerProblem, requestID: String?, retryAt: Date?)
    /// The card is finished on the web, at this address of the signed-in server.
    case console(URL?)
}

/// Whether the agent has a stored answer. Each answer is handed over in a chat turn of its own.
public enum SetupHandOver: Equatable, Sendable {
    /// Waits for the chat to be free.
    case queued
    case sending
    /// The agent may not have it; the person can hand it over.
    case offered
    /// The agent has it, but its reply did not finish.
    case unanswered
}

/// Where a card can be answered from here.
public enum SetupCardsAccess: Equatable, Sendable {
    case answering
    /// This sign-in was not given the permission.
    case signInAgain
    /// The server or the workspace does not offer cards in the app.
    case elsewhere
}

/// The setup cards of one chat, as the workspace's list holds them, and answering them.
///
/// The list is the one truth: a card a stream showed is only a sign to read it. An answer is sent
/// once per press and never again on its own; when its outcome is unknown the card is read again
/// before the person may decide. Nothing of the cards or the answers is stored on the device.
@MainActor
@Observable
public final class ChatSetupCards {
    /// Every card the last read held.
    public private(set) var listed: [SetupAction] = []
    public private(set) var answers: [String: SetupAnswerState] = [:]
    /// Why the last read of the list failed.
    public private(set) var failure: LoadFailure?
    /// A reply showed a card that this app may not be able to list.
    public private(set) var sawCard = false

    private var handOvers: [String: SetupHandOver] = [:]
    /// Cards that were open while this chat was, so they can show how they ended.
    private var seen: Set<String> = []
    @ObservationIgnored private var agentKeys: [String: String] = [:]
    @ObservationIgnored private var refusals: [String: Int] = [:]
    /// Cards with an answer on its way or being checked, so a second press sends nothing.
    @ObservationIgnored private var busy: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var holdUntil: Date?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false

    private let services: ChatServices
    @ObservationIgnored weak var conversation: ChatConversation?

    /// The most cards the server's list holds; it does not always say that it left some out.
    static let listPage = 50
    /// How often the cards are read while one waits for an answer that may come from elsewhere.
    static let recheckInterval: TimeInterval = 15
    static let elsewhereSendingDelay: TimeInterval = 5
    static let maximumBusyRefusals = 3

    init(services: ChatServices) {
        self.services = services
    }

    public var access: SetupCardsAccess {
        guard services.supports.setupActions else { return .elsewhere }
        switch services.actions {
        case .on: return .answering
        case .scopeRequired: return .signInAgain
        default: return .elsewhere
        }
    }

    /// The server's clock decides in the end; this only chooses what to offer.
    public var now: Date { services.now() }

    /// The cards to show, oldest first: those that wait for something, and those that did while
    /// this chat was open.
    public var cards: [SetupAction] {
        let now = services.now()
        return listed
            .filter { Self.isWaiting($0, at: now) || $0.continuationOwed || seen.contains($0.id) }
            .sorted { ($0.createdAt.date ?? .distantPast) < ($1.createdAt.date ?? .distantPast) }
    }

    /// A card that this app cannot read counts as open unless the server clearly says it is not.
    private static func isWaiting(_ card: SetupAction, at now: Date) -> Bool {
        !card.status.isOver && (card.expiresAt.date.map { $0 > now } ?? true)
    }

    private var workspaceID: String { services.workspaceID }
    private var sessionKey: String? { conversation?.sessionKey }

    /// Who may answer is the server's decision; a member is offered only their own questions.
    public func isForOwnerOnly(_ card: SetupAction) -> Bool {
        !services.role.mayManageWorkspace && card.kind != .choiceRequest
    }

    /// Whether this app offers to answer the card now.
    public func offersAnswer(_ card: SetupAction) -> Bool {
        guard access == .answering, card.isOpen(at: services.now()), let ask = card.ask, !isForOwnerOnly(card) else {
            return false
        }
        if case .upload = ask, !services.supports.chatAttachments { return false }
        switch answers[card.id] {
        case .console: return false
        case .problem(let problem, _, _):
            switch problem {
            case .forbidden, .signInAgain, .gone, .off, .signedOut: return false
            default: return true
            }
        default: return true
        }
    }

    /// How handing the stored answer to the agent stands; nil when there is nothing to say.
    public func handOver(of card: SetupAction) -> SetupHandOver? {
        if let state = handOvers[card.id] {
            // Nothing sends it while the AI question is open, so it is offered and pressing asks.
            return state == .queued && conversation?.needsAIConsent == true ? .offered : state
        }
        // During a reply the agent may be taking it right now.
        return card.continuationOwed && conversation?.isRunning != true ? .offered : nil
    }

    /// The console page of this chat, when the server named its console.
    public var consoleURL: URL? {
        ChatConsole.chatURL(origin: services.consoleOrigin, workspaceID: workspaceID, sessionKey: sessionKey)
    }

    // MARK: Reading

    /// Reads the list again. Returns whether it was read.
    @discardableResult
    public func refresh() async -> Bool {
        guard !isClosed, access == .answering, let sessionKey else { return false }
        if let holdUntil, services.now() < holdUntil { return false }
        generation += 1
        let generation = generation
        do {
            var list = try await services.client.setupActions(
                workspaceID: workspaceID, sessionKey: sessionKey, tokens: services.tokens)
            var found = list.actions
            // Older open cards may be left out, so they are asked for by themselves.
            if list.truncated || list.actions.count >= Self.listPage {
                list = try await services.client.setupActions(
                    workspaceID: workspaceID, sessionKey: sessionKey, status: .pending, tokens: services.tokens)
                let ids = Set(found.map(\.id))
                found += list.actions.filter { !ids.contains($0.id) }
            }
            guard generation == self.generation, !isClosed else { return false }
            take(found.filter { $0.sessionKey == sessionKey })
            return true
        } catch {
            guard generation == self.generation, !isClosed, !Task.isCancelled else { return false }
            let failure = LoadFailure(error)
            if failure.kind == .rateLimited, case .server(_, _, _, let wait?, _)? = (error as? RelayFailure)?.relayError {
                holdUntil = services.now().addingTimeInterval(TimeInterval(wait))
            }
            if failure.endsAccess { listed = [] }
            self.failure = failure
            return false
        }
    }

    private func take(_ cards: [SetupAction]) {
        failure = nil
        holdUntil = nil
        listed = cards
        let now = services.now()
        for card in cards {
            if Self.isWaiting(card, at: now) { seen.insert(card.id) }
            // What was not known about an answer is settled by a card that closed.
            if !card.isOpen(at: now), !busy.contains(card.id) {
                switch answers[card.id] {
                case .unconfirmed, .unverified: answers[card.id] = nil
                case .problem(let problem, _, _) where problem != .changed: answers[card.id] = nil
                default: break
                }
            }
        }
        pollWhileWaiting()
    }

    /// Reads the cards again from time to time while one on screen waits for an answer.
    private func pollWhileWaiting() {
        guard pollTask == nil, isOnScreen, hasOpenQuestion else { return }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.isOnScreen, self.hasOpenQuestion {
                do { try await self.services.sleep(Self.recheckInterval) } catch { break }
                guard !Task.isCancelled, self.isOnScreen else { break }
                await self.refresh()
            }
            if !Task.isCancelled { self?.pollTask = nil }
        }
    }

    private var isOnScreen: Bool { !isClosed && conversation?.isOnScreen == true }

    private var hasOpenQuestion: Bool {
        listed.contains { $0.ask != nil && $0.isOpen(at: services.now()) }
    }

    func leave() {
        pollTask?.cancel()
        pollTask = nil
    }

    func close() {
        isClosed = true
        leave()
        generation += 1
        listed = []
        answers = [:]
        handOvers = [:]
        busy = []
        seen = []
    }

    /// A reply showed a card: the list may be behind.
    func streamedCard() {
        sawCard = true
        Task { [weak self] in await self?.refresh() }
    }

    // MARK: Answering

    /// Sends one answer. Nothing is sent before the person agreed to the AI model reading what they
    /// type, or while an earlier answer to this card is on its way.
    public func answer(_ cardID: String, with response: SetupResponse) async {
        guard let card = begin(cardID) else { return }
        defer { busy.remove(cardID) }
        await send(response, to: card)
    }

    /// Uploads the chosen files and answers an upload card with them.
    public func answer(_ cardID: String, files: [ChatDraftAttachment]) async {
        guard let card = listed.first(where: { $0.id == cardID }), case .upload(let ask)? = card.ask,
              !files.isEmpty, ask.allowsMany || files.count == 1, files.count <= ChatFileSafety.maxFilesPerMessage
        else { return }
        for file in files {
            if file.data.isEmpty { return reject(cardID, .empty, file) }
            if file.data.count > ask.byteLimit { return reject(cardID, .tooLarge, file) }
            if !ask.accepts(fileName: file.fileName, mimeType: file.mimeType) { return reject(cardID, .typeRefused, file) }
        }
        guard begin(cardID) != nil else { return }
        defer { busy.remove(cardID) }
        var paths: [String] = []
        for file in files {
            do {
                let upload = try await services.client.uploadChatMedia(
                    workspaceID: workspaceID, data: file.data, fileName: file.fileName, contentType: file.mimeType,
                    tokens: services.tokens)
                guard !isClosed else { return }
                paths.append(upload.path)
            } catch {
                guard !isClosed else { return }
                say(cardID, .problem(.file(ChatAttachmentProblem(uploading: file.fileName, error)), requestID: LoadFailure(error).requestID, retryAt: nil))
                return
            }
        }
        await send(.upload(files: paths), to: card)
    }

    private func reject(_ cardID: String, _ kind: ChatAttachmentProblem.Kind, _ file: ChatDraftAttachment) {
        say(cardID, .problem(.file(ChatAttachmentProblem(kind: kind, fileName: file.fileName)), requestID: nil, retryAt: nil))
    }

    private func begin(_ cardID: String) -> SetupAction? {
        guard !isClosed, !busy.contains(cardID), services.consent.isAllowed(workspaceID: workspaceID),
              let card = listed.first(where: { $0.id == cardID }), offersAnswer(card),
              answers[cardID] != .unverified else { return nil }
        if case .problem(.rateLimited, _, let retryAt?)? = answers[cardID], services.now() < retryAt { return nil }
        busy.insert(cardID)
        answers[cardID] = .sending
        return card
    }

    private func send(_ response: SetupResponse, to card: SetupAction) async {
        do {
            let result = try await services.client.respondSetupAction(
                workspaceID: workspaceID, actionID: card.id, response: response, tokens: services.tokens)
            guard !isClosed else { return }
            guard result.action.id == card.id, result.action.sessionKey == card.sessionKey else {
                return await settleUnknown(card.id)
            }
            // A read begun before the answer must not bring the open card back.
            generation += 1
            replace(result.action)
            say(card.id, nil)
            if let next = result.continuation, next.sessionKey == sessionKey, next.actionID == card.id {
                agentKeys[card.id] = next.agentKey
                queue(card.id)
            } else {
                await refresh()
            }
        } catch let refusal as SetupActionRefusal {
            guard !isClosed else { return }
            if let live = refusal.card, live.id == card.id, live.sessionKey == card.sessionKey {
                generation += 1
                replace(live)
            }
            if refusal.code == "console_required" {
                say(card.id, .console(ChatConsole.trusted(refusal.consoleURL, origin: services.consoleOrigin) ?? consoleURL))
            } else {
                say(card.id, .problem(.changed, requestID: refusal.relayError.requestID, retryAt: nil))
                await refresh()
            }
        } catch {
            guard !isClosed else { return }
            guard let problem = Self.problem(of: error) else { return await settleUnknown(card.id) }
            var retryAt: Date?
            if problem == .rateLimited, case .server(_, _, _, let wait?, _)? = (error as? RelayFailure)?.relayError {
                retryAt = services.now().addingTimeInterval(TimeInterval(wait))
            }
            say(card.id, .problem(problem, requestID: LoadFailure(error).requestID, retryAt: retryAt))
            if problem != .offline, problem != .signedOut, problem != .rateLimited { await refresh() }
        }
    }

    /// What a failed answer means. Only one the server clearly refused, or that never left, is a
    /// problem to name; anything else may have been taken (nil).
    static func problem(of error: Error) -> SetupAnswerProblem? {
        if let auth = error as? AuthError {
            // Without a usable sign-in no answer was sent.
            if case .refreshUnavailable = auth { return .offline }
            return .signedOut
        }
        guard let relay = (error as? RelayFailure)?.relayError else { return nil }
        switch relay {
        case .invalidInput:
            return .refused
        case .transport(let code, _):
            return ChatFailure.neverSentTransportCodes.contains(code) ? .offline : nil
        case .server(let status, let code, _, _, _):
            switch code {
            case "forbidden": return .forbidden
            case "scope_required": return .signInAgain
            case "not_found": return .gone
            case "client_unavailable", "unsupported": return .off
            default: break
            }
            if ChatFailure.isUnsettled(status) { return nil }
            switch status {
            case 401: return .signedOut
            case 403: return .forbidden
            case 404: return .gone
            case 409: return .changed
            case 413: return .tooLong
            case 429: return .rateLimited
            default: return .refused
            }
        case .unexpectedStatus, .decoding, .streamEndedWithoutTerminal, .responseTooLarge:
            return nil
        }
    }

    /// Says what became of an answer whose outcome is unknown, from a fresh read.
    private func settleUnknown(_ cardID: String) async {
        say(cardID, .checking)
        let read = await refresh()
        guard !isClosed else { return }
        guard read, let card = listed.first(where: { $0.id == cardID }) else { return say(cardID, .unverified) }
        say(cardID, card.isOpen(at: services.now()) ? .unconfirmed : nil)
    }

    /// Reads the card again after an answer of unknown outcome that could not be checked.
    public func check(_ cardID: String) async {
        guard !isClosed, !busy.contains(cardID) else { return }
        busy.insert(cardID)
        defer { busy.remove(cardID) }
        holdUntil = nil
        await settleUnknown(cardID)
    }

    private func say(_ cardID: String, _ state: SetupAnswerState?) {
        answers[cardID] = state
    }

    private func replace(_ card: SetupAction) {
        seen.insert(card.id)
        if let index = listed.firstIndex(where: { $0.id == card.id }) { listed[index] = card }
    }

    // MARK: Handing the answer to the agent

    /// The person asks to hand a stored answer over.
    public func tellAgent(_ cardID: String) {
        guard !isClosed, handOvers[cardID] == nil || handOvers[cardID] == .queued, listed.contains(where: { $0.id == cardID && $0.continuationOwed })
        else { return }
        refusals[cardID] = nil
        queue(cardID)
    }

    private func queue(_ cardID: String) {
        handOvers[cardID] = .queued
        handOverNext()
    }

    /// Sends the next waiting answer, when the chat is free. One at a time.
    func handOverNext() {
        guard !isClosed, !handOvers.values.contains(.sending),
              let cardID = listed.map(\.id).first(where: { handOvers[$0] == .queued }),
              let conversation else { return }
        let agentKey = agentKeys[cardID] ?? conversation.agentKey
        if conversation.startContinuation(cardID, agentKey: agentKey) { handOvers[cardID] = .sending }
    }

    /// A turn of the chat ended: the list may be behind, and a waiting answer may go now.
    func turnEnded() async {
        let read = await refresh()
        guard !isClosed else { return }
        if read {
            // Offered again only while the list says the agent still waits for it.
            for (id, state) in handOvers where state == .queued && !listed.contains(where: { $0.id == id && $0.continuationOwed }) && refusals[id] != nil {
                handOvers[id] = nil
            }
        }
        handOverNext()
    }

    /// The server took the turn: the agent has the answer.
    func handOverTaken(_ cardID: String) {
        handOvers[cardID] = nil
        refusals[cardID] = nil
        guard let card = listed.first(where: { $0.id == cardID }) else { return }
        replace(card.settled())
    }

    func handOverUnanswered(_ cardID: String) {
        handOverTaken(cardID)
        handOvers[cardID] = .unanswered
    }

    /// Nothing was taken for a reason that may pass: the list says whether to offer it again.
    func handOverNotSent(_ cardID: String) {
        handOvers[cardID] = nil
    }

    /// A reply is running in this chat; the answer goes once it ended.
    func handOverBusy(_ cardID: String) {
        let count = (refusals[cardID] ?? 0) + 1
        refusals[cardID] = count
        handOvers[cardID] = count < Self.maximumBusyRefusals ? .queued : nil
    }

    /// The server refused the turn and said why.
    func handOverRefused(_ cardID: String, reason: String) async {
        switch reason {
        case "continuation_sent":
            handOverTaken(cardID)
        case "continuation_in_progress":
            // Another request is sending it now, and may still fail: the card stays and is read again.
            handOvers[cardID] = nil
            let services = services
            do { try await services.sleep(Self.elsewhereSendingDelay) } catch { return }
            await refresh()
        default:
            // `action_closed` and reasons added later: list again, and send only if it is still owed.
            handOvers[cardID] = nil
            await refresh()
        }
    }
}

/// Links into the signed-in server's console, built from the session alone.
public enum ChatConsole {
    public static func chatURL(origin: URL?, workspaceID: String, sessionKey: String?) -> URL? {
        guard let origin, let sessionKey, var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.percentEncodedPath = "/workspaces/\(RelayConsoleText.encoded(workspaceID))/chat"
        parts.percentEncodedQuery = "session=\(RelayConsoleText.encoded(sessionKey))"
        return parts.url
    }

    /// A link the server named, only when it is on the console origin this session trusts.
    public static func trusted(_ raw: String?, origin: URL?) -> URL? {
        guard let raw, let origin, raw.utf8.count <= 2048,
              raw.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && $0 != "\\" }),
              let url = URL(string: raw), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.host?.lowercased() == origin.host?.lowercased(), (url.port ?? 443) == (origin.port ?? 443)
        else { return nil }
        return url
    }
}

private enum RelayConsoleText {
    static func encoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
