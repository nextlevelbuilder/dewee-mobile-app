import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The Chats section of the open workspace: whether chat is allowed there, the member's own chats,
/// and every open conversation. It lives and ends with the workspace.
///
/// Chat is shown only when the workspace's `chat` capability is exactly `on`. Any other state,
/// an unknown one included, keeps chat closed and explains why in one sentence (fail closed). The
/// app never decides access itself; the Gateway checks every call again.
@MainActor
@Observable
public final class ChatStore: WorkspaceStore {
    public enum Access: Equatable, Sendable {
        case loading
        /// The Gateway reports chat as not usable here (any state other than `on`).
        case unavailable(CapabilityState)
        case offline(requestID: String?)
        /// Sign-in, membership or permission ended.
        case revoked(requestID: String?)
        case failed(code: String?, requestID: String?)
        case ready
    }

    public private(set) var access: Access = .loading
    public private(set) var sessions: [ChatSessionSummary] = []
    /// A failed refresh of an already shown list (the list stays visible).
    public private(set) var listFailure: ChatFailure?
    public private(set) var isRefreshing = false
    /// Whether the server holds older chats than the ones listed.
    public private(set) var hasMoreSessions = false
    public private(set) var isLoadingMoreSessions = false

    @ObservationIgnored private var conversations: [String: ChatConversation] = [:]
    /// Counts the conversations another one of the same chat took over. A screen that shows one is
    /// drawn again and finds the other.
    private var takenOver = 0
    @ObservationIgnored private var loadGeneration = 0
    /// Counts reads that replace the list; only the latest one may change it.
    @ObservationIgnored private var listGeneration = 0
    /// How many of the server's rows were read, listed or not.
    @ObservationIgnored private var nextSessionOffset = 0

    /// The agents a new chat can name. Read with the chats; a failure leaves the main agent only.
    public private(set) var agents: ChatAgentsState = .loading
    /// Opens files agents delivered in these chats.
    public let files: ChatFileOpener

    private var context: WorkspaceContext
    private let client: RelayClient
    private let drafts: ChatDraftStore
    private let services: ChatServices
    @ObservationIgnored private var hasReadSupports = false
    @ObservationIgnored private var isClosed = false

    private var workspaceID: String { context.workspaceID }
    /// Refuses to hand out a token once this workspace closed.
    private var tokens: AccessTokenProviding { context.tokens }

    static let sessionPageSize = 50

    public convenience init(
        context: WorkspaceContext, client: RelayClient, drafts: ChatDraftStore, consent: any ChatAIConsent
    ) {
        self.init(
            context: context, client: client, drafts: drafts, consent: consent, now: { Date() },
            sleep: { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) })
    }

    init(
        context: WorkspaceContext, client: RelayClient, drafts: ChatDraftStore, consent: any ChatAIConsent,
        now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.context = context
        self.client = client
        self.drafts = drafts
        services = ChatServices(
            workspaceID: context.workspaceID, client: client, tokens: context.tokens, drafts: drafts, consent: consent,
            now: now, sleep: sleep)
        files = ChatFileOpener(services: services)
        takeAccess()
    }

    private func takeAccess() {
        services.actions = context.capabilities.state(of: .actions)
        services.ownAttachments = context.capabilities.state(of: .chat, child: "own_attachments")
        services.role = context.role
    }

    /// Whether messages can carry photos and files on this server.
    public var takesAttachments: Bool { services.supports.chatAttachments }

    // MARK: Workspace

    /// The app came back. Open chats catch up as well: a reply cut off meanwhile is looked up in
    /// history, and nothing is sent.
    public func refresh() async {
        switch access {
        case .loading: break // the screen's first read is under way or still to come
        case .ready:
            conversations.values.forEach { $0.catchUp() }
            await refreshSessions()
            await readServerOffers(isRefresh: true)
        default: await load()
        }
    }

    /// A new role changes nothing here while chat stays open, so replies under way go on.
    public func adopt(_ context: WorkspaceContext) -> Bool {
        guard context.capabilities.state(of: .chat).isUsable == self.context.capabilities.state(of: .chat).isUsable,
              context.capabilities.state(of: .chat).isUsable else { return false }
        self.context = context
        takeAccess()
        return true
    }

    /// Stops every open stream (sign-out, workspace switch). Late results are dropped.
    public func close() {
        loadGeneration += 1
        listGeneration += 1
        conversations.values.forEach { $0.shutdown() }
        conversations.removeAll()
        isClosed = true
        files.close()
        sessions = []
        hasMoreSessions = false
        isRefreshing = false
        isLoadingMoreSessions = false
        agents = .loading
    }

    // MARK: Loading

    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let state = context.capabilities.state(of: .chat)
        guard state.isUsable else {
            access = .unavailable(state)
            return
        }
        access = .loading
        listFailure = nil
        do {
            let list = try await client.sessions(workspaceID: workspaceID, limit: Self.sessionPageSize, tokens: tokens)
            guard generation == loadGeneration else { return }
            listGeneration += 1
            isRefreshing = false
            isLoadingMoreSessions = false
            sessions = []
            append(list, from: 0)
            access = .ready
            Task { [weak self] in await self?.readServerOffers() }
        } catch {
            // A cancelled read (the screen went away) stays "loading" and is asked for again.
            guard generation == loadGeneration, !Task.isCancelled else { return }
            access = Self.access(for: error)
        }
    }

    /// Adds one page read at `offset`. The list is ordered by last use, so a chat used between two
    /// reads can move and come twice: it is shown once. More is offered only while the server's
    /// total says so.
    private func append(_ page: ChatSessionList, from offset: Int) {
        let shown = Set(sessions.map(\.key))
        sessions += page.sessions.filter { !shown.contains($0.key) }
        nextSessionOffset = offset + page.sessions.count
        hasMoreSessions = !page.sessions.isEmpty && nextSessionOffset < page.total
    }

    /// Reads the next older chats.
    public func loadMoreSessions() async {
        guard access == .ready, hasMoreSessions, !isLoadingMoreSessions, !isRefreshing, !isClosed else { return }
        let generation = listGeneration
        let offset = nextSessionOffset
        isLoadingMoreSessions = true
        defer { if generation == listGeneration { isLoadingMoreSessions = false } }
        do {
            let page = try await client.sessions(
                workspaceID: workspaceID, limit: Self.sessionPageSize, offset: offset, tokens: tokens)
            guard generation == listGeneration else { return }
            append(page, from: offset)
            listFailure = nil
        } catch {
            guard generation == listGeneration, !Task.isCancelled else { return }
            show(listError: error)
        }
    }

    /// Reloads the chat list in place (pull to refresh, after a reply), as far as it was read.
    public func refreshSessions() async {
        guard access == .ready, !isClosed else { return }
        listGeneration += 1
        let generation = listGeneration
        isRefreshing = true
        isLoadingMoreSessions = false
        defer { if generation == listGeneration { isRefreshing = false } }
        do {
            let wanted = nextSessionOffset
            var pages: [(offset: Int, page: ChatSessionList)] = []
            var offset = 0
            repeat {
                let page = try await client.sessions(
                    workspaceID: workspaceID, limit: Self.sessionPageSize, offset: offset, tokens: tokens)
                guard generation == listGeneration else { return }
                pages.append((offset, page))
                offset += page.sessions.count
                if page.sessions.isEmpty || offset >= page.total { break }
            } while offset < wanted
            sessions = []
            pages.forEach { append($0.page, from: $0.offset) }
            listFailure = nil
            for session in sessions {
                openConversation(session.key)?.update(from: session)
            }
        } catch {
            guard generation == listGeneration, !Task.isCancelled else { return }
            show(listError: error)
        }
    }

    /// A read of an already shown list failed: the list stays unless access to it ended.
    private func show(listError error: Error) {
        let failure = ChatFailure.from(error, turnText: nil, mayHaveLanded: false)
        if failure.kind == .accessEnded {
            access = .revoked(requestID: failure.requestID)
        } else {
            listFailure = failure
        }
    }

    /// What the server offers beside plain chat, and the agents. Neither holds up the chats: until an
    /// answer says otherwise nothing extra is offered, and a failed read is tried again on refresh.
    private func readServerOffers(isRefresh: Bool = false) async {
        async let offers: Void = readSupports()
        async let agents: Void = isRefresh ? refreshAgents() : loadAgents()
        _ = await (offers, agents)
    }

    private func readSupports() async {
        guard !hasReadSupports, let meta = try? await client.meta(), !isClosed, !hasReadSupports else { return }
        hasReadSupports = true
        services.supports = meta.supports
        services.consoleOrigin = meta.consoleOrigin
        conversations.values.forEach { $0.followRunIfAny() }
        for conversation in conversations.values where conversation.isOnScreen {
            await conversation.setup.turnEnded()
        }
    }

    public func loadAgents() async {
        if case .loaded = agents { return }
        agents = .loading
        do {
            let list = try await client.agents(workspaceID: workspaceID, tokens: tokens)
            guard !isClosed else { return }
            agents = .loaded(ChatAgentChoice.list(list))
        } catch {
            guard !isClosed else { return }
            agents = .failed(LoadFailure(error))
        }
    }

    /// Reads the agents again in place, so one added or removed meanwhile shows; a failed read keeps
    /// the known ones.
    private func refreshAgents() async {
        guard case .loaded = agents else { return await loadAgents() }
        guard let list = try? await client.agents(workspaceID: workspaceID, tokens: tokens), !isClosed else { return }
        agents = .loaded(ChatAgentChoice.list(list))
    }

    /// The agent a chat talks to, when its name is known.
    public func agentName(of conversation: ChatConversation) -> String? {
        guard case .loaded(let choices) = agents else { return nil }
        let choice = conversation.agentKey.map { key in choices.first { $0.key == key } } ?? choices.first(where: \.isSuper)
        return choice.flatMap { $0.name.isEmpty ? nil : $0.name }
    }

    static func access(for error: Error) -> Access {
        if let auth = error as? AuthError {
            if case .refreshUnavailable(let relay) = auth { return access(for: relay) }
            return .revoked(requestID: auth.requestID)
        }
        guard let relay = error as? RelayError else { return .failed(code: nil, requestID: nil) }
        if relay.isOffline { return .offline(requestID: relay.requestID) }
        switch relay {
        case .server(let status, _, _, _, let id) where status == 401 || status == 403 || status == 404:
            return .revoked(requestID: id)
        case .server(_, let code, _, _, let id):
            return .failed(code: code, requestID: id)
        default:
            return .failed(code: nil, requestID: relay.requestID)
        }
    }

    // MARK: Conversations

    /// The conversation of a listed chat, kept while the workspace is open so its draft, progress
    /// and stream survive leaving the screen.
    public func conversation(for session: ChatSessionSummary) -> ChatConversation {
        conversation(sessionKey: session.key, title: session.title)
    }

    /// The conversation behind a link from elsewhere (search, a task). It may be older than the
    /// listed chats; the Gateway decides whether it can be read.
    public func conversation(sessionKey: String, title: String? = nil) -> ChatConversation {
        if let existing = openConversation(sessionKey) { return existing }
        let listed = sessions.first { $0.key == sessionKey }
        let conversation = ChatConversation(
            services: services, sessionKey: sessionKey, title: title ?? listed?.title ?? "", agentKey: listed?.agentKey)
        register(conversation)
        return conversation
    }

    /// A new chat, with one agent when `agentKey` names it. A new chat with the same agent whose
    /// draft was kept from an earlier run (relaunch, workspace switch) and that no open chat owns
    /// comes back first, with that draft, in a stable order, so no kept text is unreachable.
    /// Next comes an open one whose message was not delivered or may not have been, since no list shows
    /// it. Otherwise the one unsent new chat is reused, so its draft is not split across copies; only
    /// then is a fresh one started.
    public func newConversation(agentKey: String? = nil) -> ChatConversation? {
        guard !isClosed, access == .ready, agentKey.map(ChatTurnRequest.isAgentKey) ?? true else { return nil }
        let prefix = ChatDraftStore.key(workspaceID: workspaceID, chat: "")
        let keptID = drafts.keys(withPrefix: prefix)
            .map { String($0.dropFirst(prefix.count)) }
            .first {
                ChatConversation.isNewChatDraftName($0) && conversations[$0] == nil
                    && ChatConversation.agentKey(ofNewChat: $0) == agentKey
            }
        if keptID == nil {
            let open = conversations.values.filter { $0.newChatAgentKey == agentKey }
            if let found = open.first(where: \.isNewChatWithKeptMessages) ?? open.first(where: \.isUnstartedNewChat) {
                return found
            }
        }
        let conversation = ChatConversation(
            services: services, sessionKey: nil, title: "", agentKey: agentKey, localID: keptID)
        register(conversation)
        return conversation
    }

    /// Gives an unsent new chat another agent. An agent belongs to a chat from its first message, so
    /// this is another new chat, and what was written moves to it unless that one has its own text.
    public func chooseAgent(_ agentKey: String?, for conversation: ChatConversation) -> ChatConversation? {
        guard conversation.isUnstartedNewChat, conversation.newChatAgentKey != agentKey else { return conversation }
        guard let chosen = newConversation(agentKey: agentKey) else { return nil }
        conversation.handOverDraft(to: chosen)
        return chosen
    }

    public func conversation(id: String) -> ChatConversation? {
        _ = takenOver
        return openConversation(id)
    }

    /// By its id or session key: a chat started on this device keeps its local id after the Gateway
    /// names it, and a link may still hold the key.
    private func openConversation(_ name: String) -> ChatConversation? {
        conversations[name] ?? conversations.values.first { $0.sessionKey == name }
    }

    /// Whether the listed chat is replying right now (shown in the list).
    public func isRunning(sessionKey: String) -> Bool {
        conversations.values.contains { $0.sessionKey == sessionKey && $0.isRunning }
    }

    private func register(_ conversation: ChatConversation) {
        conversations[conversation.id] = conversation
        conversation.onSessionNaming = { [weak self] in self?.endOther(than: $0, named: $1) }
        conversation.onSessionStarted = { [weak self] _ in
            Task { await self?.refreshSessions() }
        }
        conversation.onTurnEnded = { [weak self] _ in
            Task { await self?.refreshSessions() }
        }
    }

    /// The list can show a new chat before its key arrives here, and then opens it a second time. It
    /// stays one chat: the conversation that follows the reply takes the key, and the other one ends
    /// first, so neither writes over the other's text.
    private func endOther(than conversation: ChatConversation, named sessionKey: String) {
        guard let other = conversations.removeValue(forKey: sessionKey) else { return }
        conversation.takeOver(other)
        takenOver += 1
    }

    /// Every draft is removed whenever the session ends, by the person or by the server
    /// (revoked, expired), so nothing typed under one sign-in is shown to the next one on this
    /// device and no unsent text stays on disk after sign-out.
    public static func removeAllDrafts(_ drafts: ChatDraftStore) {
        drafts.removeAll { _ in true }
    }
}
