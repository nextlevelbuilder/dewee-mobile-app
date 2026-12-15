import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The signed-in Chats section: the workspace, whether chat is allowed there, the member's own
/// chats, and every open conversation.
///
/// Chat is shown only when the workspace's `chat` capability is exactly `on`. Any other state,
/// an unknown one included, keeps chat closed and explains why in one sentence (fail closed). The
/// app never decides access itself; the Gateway checks every call again.
@MainActor
@Observable
final class ChatStore {
    enum Access: Equatable {
        case loading
        /// The account has no workspace yet.
        case noWorkspace
        /// The Gateway reports chat as not usable here (any state other than `on`).
        case unavailable(CapabilityState)
        case offline(requestID: String?)
        /// Sign-in, membership or permission ended.
        case revoked(requestID: String?)
        case failed(code: String?, requestID: String?)
        case ready
    }

    private(set) var access: Access = .loading
    private(set) var workspaces: [Workspace] = []
    private(set) var workspace: Workspace?
    private(set) var sessions: [ChatSessionSummary] = []
    /// A failed refresh of an already shown list (the list stays visible).
    private(set) var listFailure: ChatFailure?
    private(set) var isRefreshing = false

    @ObservationIgnored private var conversations: [String: ChatConversation] = [:]
    @ObservationIgnored private var loadGeneration = 0

    private let client: RelayClient
    private let tokens: AccessTokenProviding
    private let drafts: ChatDraftStore
    private let defaults: UserDefaults
    let consent: AIConsentStore

    static let selectedWorkspaceKey = "dewee.chat.selectedWorkspaceID"
    static let sessionPageSize = 50

    init(
        client: RelayClient, tokens: AccessTokenProviding, drafts: ChatDraftStore, consent: AIConsentStore,
        defaults: UserDefaults = .standard
    ) {
        self.client = client
        self.tokens = tokens
        self.drafts = drafts
        self.consent = consent
        self.defaults = defaults
    }

    // MARK: Loading

    /// Reads the memberships, picks the last used workspace (or the first), then its capabilities
    /// and chats.
    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        access = .loading
        do {
            let list = try await client.workspaces(tokens: tokens)
            guard generation == loadGeneration else { return }
            workspaces = list.workspaces
            let saved = defaults.string(forKey: Self.selectedWorkspaceKey)
            guard let chosen = list.workspaces.first(where: { $0.id == saved }) ?? list.workspaces.first else {
                workspace = nil
                sessions = []
                access = .noWorkspace
                return
            }
            await open(chosen, generation: generation)
        } catch {
            guard generation == loadGeneration else { return }
            access = Self.access(for: error)
        }
    }

    func selectWorkspace(_ id: String) async {
        guard let chosen = workspaces.first(where: { $0.id == id }), chosen.id != workspace?.id else { return }
        loadGeneration += 1
        await open(chosen, generation: loadGeneration)
    }

    private func open(_ chosen: Workspace, generation: Int) async {
        if workspace?.id != chosen.id {
            shutdownConversations()
            sessions = []
        }
        workspace = chosen
        defaults.set(chosen.id, forKey: Self.selectedWorkspaceKey)
        access = .loading
        listFailure = nil
        do {
            let capabilities = try await client.capabilities(workspaceID: chosen.id, tokens: tokens)
            guard generation == loadGeneration else { return }
            let state = capabilities.state(of: "chat")
            guard state.isUsable else {
                access = .unavailable(state)
                return
            }
            let list = try await client.sessions(workspaceID: chosen.id, limit: Self.sessionPageSize, tokens: tokens)
            guard generation == loadGeneration else { return }
            sessions = list.sessions
            access = .ready
        } catch {
            guard generation == loadGeneration else { return }
            access = Self.access(for: error)
        }
    }

    /// Reloads the chat list in place (pull to refresh, after a reply).
    func refreshSessions() async {
        guard access == .ready, let workspaceID = workspace?.id else { return }
        let generation = loadGeneration
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let list = try await client.sessions(workspaceID: workspaceID, limit: Self.sessionPageSize, tokens: tokens)
            guard generation == loadGeneration else { return }
            sessions = list.sessions
            listFailure = nil
            for session in list.sessions {
                // A chat started here is registered under its local id; match it by session key.
                let open = conversations[session.key] ?? conversations.values.first { $0.sessionKey == session.key }
                open?.updateTitle(session.title)
            }
        } catch {
            guard generation == loadGeneration else { return }
            let failure = ChatFailure.from(error, turnText: nil, mayHaveLanded: false)
            if failure.kind == .accessEnded {
                access = .revoked(requestID: failure.requestID)
            } else {
                listFailure = failure
            }
        }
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

    /// The conversation of a listed chat, kept while the app runs so its draft, progress and
    /// stream survive leaving the screen.
    func conversation(for session: ChatSessionSummary) -> ChatConversation? {
        guard let workspaceID = workspace?.id else { return nil }
        // A chat started on this device keeps its local id after the Gateway names it.
        if let existing = conversations[session.key] ?? conversations.values.first(where: { $0.sessionKey == session.key }) {
            return existing
        }
        let conversation = ChatConversation(
            workspaceID: workspaceID, sessionKey: session.key, title: session.title,
            client: client, tokens: tokens, drafts: drafts
        )
        register(conversation)
        return conversation
    }

    /// A new chat. A new chat whose draft was kept from an earlier run (relaunch, workspace switch)
    /// and that no open chat owns comes back first, with that draft, in a stable order, so no kept
    /// text is unreachable. Otherwise the one unsent new chat is reused, so its draft is not split
    /// across copies; only then is a fresh one started.
    func newConversation() -> ChatConversation? {
        guard access == .ready, let workspaceID = workspace?.id else { return nil }
        let prefix = ChatDraftStore.key(workspaceID: workspaceID, chat: "")
        let keptID = drafts.keys(withPrefix: prefix)
            .map { String($0.dropFirst(prefix.count)) }
            .first { ChatConversation.isNewChatDraftName($0) && conversations[$0] == nil }
        if keptID == nil,
           let unstarted = conversations.values.first(where: { $0.workspaceID == workspaceID && $0.isUnstartedNewChat }) {
            return unstarted
        }
        let conversation = ChatConversation(
            workspaceID: workspaceID, sessionKey: nil, title: "",
            client: client, tokens: tokens, drafts: drafts, localID: keptID
        )
        register(conversation)
        return conversation
    }

    func conversation(id: String) -> ChatConversation? {
        conversations[id]
    }

    /// Whether the listed chat is replying right now (shown in the list).
    func isRunning(sessionKey: String) -> Bool {
        conversations.values.contains { $0.sessionKey == sessionKey && $0.isRunning }
    }

    private func register(_ conversation: ChatConversation) {
        conversations[conversation.id] = conversation
        conversation.consent = consent
        conversation.onSessionStarted = { [weak self] _ in
            Task { await self?.refreshSessions() }
        }
        conversation.onTurnEnded = { [weak self] _ in
            Task { await self?.refreshSessions() }
        }
    }

    private func shutdownConversations() {
        conversations.values.forEach { $0.shutdown() }
        conversations.removeAll()
    }

    /// Stops every open stream (sign-out, workspace switch). Late results are dropped.
    func shutdown() {
        loadGeneration += 1
        shutdownConversations()
    }

    /// Every draft is removed whenever the session ends, by the person or by the server
    /// (revoked, expired), so nothing typed under one sign-in is shown to the next one on this
    /// device and no unsent text stays on disk after sign-out.
    static func removeAllDrafts(_ drafts: ChatDraftStore) {
        drafts.removeAll { _ in true }
    }
}
