import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import Foundation
import Observation

/// App-wide state: the server check (`GET /meta`), sign-in availability and the session.
///
/// Every state shown is what the server or device actually reported; nothing is assumed to succeed.
@MainActor
@Observable
final class AppModel {
    enum ServerStatus: Equatable {
        case checking
        /// The build configuration is unusable (developer error, shown plainly).
        case misconfigured
        /// No connection to the relay.
        case offline(requestID: String)
        /// The host answered but serves no client API (404 or a non-Dewee page).
        case noClientAPI(requestID: String)
        /// Any other failure, with the code and request id to copy for support.
        case failed(code: String?, requestID: String?)
        case ready(RelayMeta, SignInAvailability)
    }

    enum SignInPhase: Equatable {
        case idle
        case inProgress
        case failed(message: String, requestID: String?)
    }

    /// Why the person is looking at sign-in again, when it was not their own choice.
    enum SessionNotice: Equatable {
        /// The stored sign-in could not be read from the Keychain.
        case storedSignInUnreadable
        /// The server ended the sign-in (revoked, expired or replayed elsewhere).
        case sessionEnded
    }

    private(set) var server: ServerStatus = .checking
    private(set) var signInPhase: SignInPhase = .idle
    private(set) var isSignedIn = false
    /// The account, its workspaces and the open one while signed in; closed, with every feature
    /// store in it, on sign-out.
    private(set) var shell: WorkspaceShell?
    private(set) var sessionNotice: SessionNotice?
    /// Scoped work (workspace data, streams) is stamped from here; every sign-out or server-ended
    /// session ends the scope so late results from the old sign-in are dropped.
    let scopes = SessionScopeController()
    /// The person's AI consent answers for this sign-in; removed when the sign-in ends.
    let consent: AIConsentStore
    /// The relay host this build talks to, shown as the account's server; nil when misconfigured.
    let serverHost: String?
    /// Support and privacy pages set in the build configuration; nil entries are not shown.
    let links: AppLinks

    private let client: RelayClient?
    private let signInFlow: SignInFlow?
    private let session: AuthSession?
    private let drafts: ChatDraftStore
    private let defaults: UserDefaults
    private let knownScopes: KnownServerScopes

    init(
        client: RelayClient?, signInFlow: SignInFlow?, session: AuthSession?,
        drafts: ChatDraftStore = ChatDraftStore(fileURL: nil), defaults: UserDefaults = .standard,
        links: AppLinks = AppLinks()
    ) {
        self.client = client
        self.signInFlow = signInFlow
        self.session = session
        self.drafts = drafts
        self.defaults = defaults
        self.links = links
        let host = client?.configuration.baseURL.host
        serverHost = host
        consent = AIConsentStore(server: host ?? "", defaults: defaults)
        knownScopes = KnownServerScopes(server: host ?? "", defaults: defaults)
        if client == nil { server = .misconfigured }
        if let session {
            Task { [weak self] in
                for await state in session.stateUpdates {
                    guard let self else { return }
                    // Only the latest state counts: a sign-out read late must not end a newer sign-in.
                    guard await session.state == state else { continue }
                    await self.apply(state)
                }
            }
        }
    }

    /// Follows the session's own state, so a sign-in the server ended leaves the signed-in UI.
    private func apply(_ state: AuthSession.State) async {
        switch state {
        case .signedIn:
            setSignedIn(true)
        case .signedOut(let reason):
            setSignedIn(false)
            await scopes.end()
            if reason == .sessionEnded { sessionNotice = .sessionEnded }
        }
    }

    /// Restores a stored sign-in, then checks the server. Every window calls this; one that opens
    /// later changes nothing that is already known.
    func start() async {
        if let session {
            do {
                let restored = try await session.restore()
                setSignedIn(restored)
            } catch {
                setSignedIn(false)
                sessionNotice = .storedSignInUnreadable
            }
        }
        if case .ready = server { return }
        await refreshServer()
    }

    func refreshServer() async {
        guard let client, let signInFlow else {
            server = .misconfigured
            return
        }
        server = .checking
        do {
            let meta = try await client.meta()
            server = .ready(meta, signInFlow.availability)
        } catch let error as RelayError {
            server = Self.status(for: error)
        } catch {
            server = .failed(code: nil, requestID: nil)
        }
    }

    static func status(for error: RelayError) -> ServerStatus {
        if error.isOffline, let id = error.requestID { return .offline(requestID: id) }
        switch error {
        case .unexpectedStatus(let status, let id) where status == 404:
            return .noClientAPI(requestID: id)
        case .server(let status, _, _, _, let id) where status == 404:
            return .noClientAPI(requestID: id)
        case .decoding(let id):
            return .noClientAPI(requestID: id)
        case .server(_, let code, _, _, let id):
            return .failed(code: code, requestID: id)
        default:
            return .failed(code: nil, requestID: error.requestID)
        }
    }

    func signIn() async {
        guard case .ready(let meta, .available) = server, let signInFlow, let session else { return }
        signInPhase = .inProgress
        do {
            let grant = try await signInFlow.run(meta: meta, scopes: signInScopes(for: meta))
            try await session.signIn(with: grant)
            setSignedIn(true)
            sessionNotice = nil
            signInPhase = .idle
        } catch SignInError.cancelled {
            signInPhase = .idle
        } catch {
            knownScopes.noteFailedSignIn(error)
            signInPhase = .failed(message: Self.signInFailureMessage(for: error), requestID: (error as? RelayError)?.requestID)
            // The server does not know something that was asked for. What `/meta` said is read again, so
            // the next try asks for what it knows now.
            if case SignInError.authorizationDenied("invalid_scope") = error { await refreshServer() }
        }
    }

    private func signInScopes(for meta: RelayMeta) -> [SignInScope] {
        SignInScopes.request(supports: meta.supports, remembered: knownScopes.scopes)
    }

    /// Whether signing in again would ask for `scope`, so that a screen never sends the person through
    /// a sign-in that cannot help. While the server check has no answer, it is assumed to.
    func asksAtSignIn(_ scope: SignInScope) -> Bool {
        guard case .ready(let meta, _) = server else { return true }
        return signInScopes(for: meta).contains(scope)
    }

    /// One plain sentence for a failed sign-in. The server refuses a mobile sign-in at the authorize
    /// step while its mobile switch is off, and at the exchange when it does not know this client.
    static func signInFailureMessage(for error: Error) -> String {
        switch error {
        case SignInError.authorizationDenied("temporarily_unavailable"):
            return String(localized: "Sign-in for the Dewee app is paused on this server. Try again later.")
        case RelayError.server(_, "invalid_client", _, _, _):
            return String(localized: "This server doesn't accept sign-in from this app yet.")
        default:
            return String(localized: "Sign-in could not be completed.")
        }
    }

    /// Leaves the signed-in state at once; the server is told last. Nothing may follow that call:
    /// it can take long, and somebody may have signed in again by the time it returns.
    func signOut() async {
        guard let session else { return }
        let revoke = await session.signOutLocally()
        setSignedIn(false)
        await scopes.end()
        _ = await revoke()
    }

    /// The Chats store of the open workspace, kept with it; its streams stop when it closes.
    func chat(in open: OpenWorkspace) -> ChatStore? {
        guard let client else { return nil }
        return open.store { ChatStore(context: $0, client: client, drafts: drafts, consent: consent) }
    }

    /// Deleting the account of this sign-in, or nil while signed out. It works without any workspace,
    /// so it is not one of the open workspace's stores.
    func accountDeletion() -> AccountDeletionStore? {
        guard let client, let session, let shell else { return nil }
        return AccountDeletionStore(relay: client, tokens: session) { @MainActor [weak self, weak shell] in
            shell != nil && self?.shell === shell
        }
    }

    /// Creates the workspace shell on sign-in and closes it, with every open stream, on sign-out.
    /// Drafts are wiped only when a signed-in session actually ends (the person's own sign-out
    /// or one the server ended), never when a stored sign-in merely could not be read yet
    /// (for example the Keychain before first unlock): the same person is still signed in.
    private func setSignedIn(_ signedIn: Bool) {
        let sessionEnded = isSignedIn && !signedIn
        isSignedIn = signedIn
        if signedIn {
            if shell == nil, let client, let session {
                shell = WorkspaceShell(
                    relay: client, tokens: session, scopes: scopes, defaults: defaults,
                    onAccountChange: { [weak self] in self?.removePersonalData() },
                    onCapabilities: { [weak self] workspaceID, capabilities in
                        self?.knownScopes.note(capabilities)
                        self?.consent.note(capabilities.aiProcessor, workspaceID: workspaceID)
                    })
            }
        } else {
            shell?.close()
            shell = nil
            if sessionEnded {
                removePersonalData()
                WorkspaceShell.forget(defaults)
            }
        }
    }

    /// What one person left on this device. Removed when their sign-in ends, and when the server
    /// reports that the sign-in belongs to someone else than the last one did.
    private func removePersonalData() {
        ChatStore.removeAllDrafts(drafts)
        consent.removeAll()
    }
}

extension AppModel {
    /// Builds the live model from the app's Info.plist (values come from `ios/Config/*.xcconfig`).
    static func live(infoDictionary: [String: Any]) -> AppModel {
        guard let configuration = try? RelayConfiguration(infoDictionary: infoDictionary) else {
            return AppModel(client: nil, signInFlow: nil, session: nil)
        }
        let client = RelayClient(configuration: configuration)
        let endpoint = RelayTokenEndpoint(client: client, clientID: configuration.clientID)
        let redirect = (infoDictionary["DeweeOAuthRedirectURI"] as? String) ?? ""
        let flow = SignInFlow(
            relayBaseURL: configuration.baseURL,
            clientID: configuration.clientID,
            redirectURI: redirect,
            authenticator: SystemWebAuthenticator(),
            endpoint: endpoint
        )
        let session = AuthSession(store: KeychainTokenStore(), endpoint: endpoint)
        let drafts = ChatDraftStore(fileURL: ChatDraftStore.defaultFileURL())
        return AppModel(
            client: client, signInFlow: flow, session: session, drafts: drafts,
            links: AppLinks(infoDictionary: infoDictionary)
        )
    }
}

/// Support and privacy pages from the build configuration (`ios/Config/*.xcconfig`). Only an
/// https address counts; anything else leaves the entry out instead of opening a broken page.
struct AppLinks: Equatable {
    static let supportInfoKey = "DeweeSupportURL"
    static let privacyInfoKey = "DeweePrivacyURL"

    var support: URL?
    var privacy: URL?

    init(support: URL? = nil, privacy: URL? = nil) {
        self.support = support
        self.privacy = privacy
    }

    init(infoDictionary: [String: Any]) {
        support = Self.httpsURL(infoDictionary[Self.supportInfoKey])
        privacy = Self.httpsURL(infoDictionary[Self.privacyInfoKey])
    }

    static func httpsURL(_ value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
              let url = URL(string: text), url.scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }
}
