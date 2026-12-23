@testable import Dewee
import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// Answers every request with one canned reply. Test-only.
private struct CannedTransport: HTTPTransport {
    let status: Int
    let body: Data
    var failure: URLError?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let failure { throw failure }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let (data, response) = try await send(request)
        return (response, AsyncThrowingStream { $0.yield(data); $0.finish() })
    }
}

private struct UnusedEndpoint: TokenEndpoint {
    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func refresh(refreshToken: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func revoke(token: String) async throws {}
}

/// In-memory `TokenStore` that can fail every read. Test-only.
private final class StubTokenStore: TokenStore, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    struct ReadFailed: Error {}
    private let lock = NSLock()
    private var stored: Credentials?
    private var failLoad: Bool

    init(_ initial: Credentials?, failLoad: Bool = false) {
        stored = initial
        self.failLoad = failLoad
    }

    var failsReads: Bool {
        get { lock.withLock { failLoad } }
        set { lock.withLock { failLoad = newValue } }
    }

    func load() throws -> Credentials? {
        try lock.withLock {
            if failLoad { throw ReadFailed() }
            return stored
        }
    }
    func save(_ credentials: Credentials) throws { lock.withLock { stored = credentials } }
    func clear() throws { lock.withLock { stored = nil } }
}

/// Rejects every refresh the way the relay rejects a revoked sign-in. Test-only.
private struct RevokingEndpoint: TokenEndpoint {
    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func refresh(refreshToken: String) async throws -> TokenGrant {
        throw RelayError.server(status: 401, code: "token_revoked", message: "", retryAfterSeconds: nil, requestID: "req-revoked")
    }
    func revoke(token: String) async throws {}
}

/// Holds every revoke until it is released, like a slow network. Test-only.
private actor SlowRevokeEndpoint: TokenEndpoint {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var revokes: Int { waiting.count }

    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func refresh(refreshToken: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func revoke(token: String) async throws { await withCheckedContinuation { waiting.append($0) } }
    func release() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

private struct NeverAuthenticator: WebAuthenticator {
    func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL { throw SignInError.cancelled }
}

@MainActor
final class AppModelTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!

    private func model(
        _ transport: CannedTransport, clientID: String = "dewee-ios", session: AuthSession? = nil,
        drafts: ChatDraftStore = ChatDraftStore(fileURL: nil), redirectURI: String = "https://sso.staging.example.invalid/mobile/callback"
    ) throws -> AppModel {
        let configuration = try RelayConfiguration(baseURL: base, clientID: clientID)
        let client = RelayClient(configuration: configuration, transport: transport)
        let flow = SignInFlow(
            relayBaseURL: base, clientID: clientID, redirectURI: redirectURI,
            authenticator: NeverAuthenticator(), endpoint: UnusedEndpoint()
        )
        return AppModel(client: client, signInFlow: flow, session: session, drafts: drafts)
    }

    private var metaOK: CannedTransport {
        get throws { CannedTransport(status: 200, body: try ConformanceFixtures.data("fixtures/http/meta-ok.json")) }
    }

    func testUnreadableStoredSignInShowsRecoveryNotice() async throws {
        let session = AuthSession(store: StubTokenStore(nil, failLoad: true), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session)
        await model.start()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(model.sessionNotice, .storedSignInUnreadable)
    }

    func testServerEndedSessionLeavesSignedInStateAndEndsScope() async throws {
        let expired = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date(timeIntervalSince1970: 0), scope: "workspaces chat")
        let session = AuthSession(store: StubTokenStore(expired), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session)
        await model.start()
        XCTAssertTrue(model.isSignedIn)
        let scope = await model.scopes.activate(accountID: "acct-synthetic", workspaceID: "ws-synthetic")

        do {
            _ = try await session.accessToken()
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AuthError, .sessionEnded(requestID: "req-revoked"))
        }
        for _ in 0..<200 where model.isSignedIn || model.sessionNotice == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(model.sessionNotice, .sessionEnded)
        let stillCurrent = await model.scopes.isCurrent(scope)
        XCTAssertFalse(stillCurrent, "work from the ended sign-in must be dropped")
    }

    func testASignInEndedElsewhereLeavesTheSignedInStateOnTheNextRequest() async throws {
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(840), scope: "workspaces chat")
        let refused = CannedTransport(status: 401, body: Data(#"{"error":{"code":"token_revoked","message":""}}"#.utf8))
        let model = try model(refused, session: AuthSession(store: StubTokenStore(valid), endpoint: RevokingEndpoint()))
        await model.start()
        let shell = try XCTUnwrap(model.shell)
        await shell.load()
        for _ in 0..<200 where model.isSignedIn || model.sessionNotice == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.isSignedIn, "the unexpired access token does not keep the app signed in")
        XCTAssertNil(model.shell)
        XCTAssertEqual(model.sessionNotice, .sessionEnded)
    }

    func testOwnSignOutClearsEveryChatDraft() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let named = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(3600), scope: "workspaces chat")
        let session = AuthSession(store: StubTokenStore(valid), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session, drafts: drafts)
        await model.start()
        XCTAssertTrue(model.isSignedIn)
        XCTAssertNotNil(model.shell)
        drafts.setDraft("unsent", for: named)
        model.consent.setAllowed(true, workspaceID: "ws_synthetic_0001")
        await model.signOut()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(model.shell)
        XCTAssertEqual(drafts.draft(for: named), "")
        XCTAssertFalse(model.consent.isAllowed(workspaceID: "ws_synthetic_0001"), "the next account is asked again")
    }

    func testASlowRevokeNeverEndsTheNextSignIn() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let key = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "new-1")
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(3600), scope: "workspaces chat")
        let endpoint = SlowRevokeEndpoint()
        let session = AuthSession(store: StubTokenStore(valid), endpoint: endpoint)
        let model = try model(try metaOK, session: session, drafts: drafts)
        await model.start()
        let signOut = Task { await model.signOut() }
        for _ in 0..<200 where await endpoint.revokes == 0 || model.isSignedIn { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertFalse(model.isSignedIn, "signing out never waits for the network")

        let grant = try JSONDecoder().decode(TokenGrant.self, from: ConformanceFixtures.data("fixtures/http/auth-exchange-ok.json"))
        try await session.signIn(with: grant)
        for _ in 0..<200 where !model.isSignedIn { try await Task.sleep(nanoseconds: 5_000_000) }
        let shell = try XCTUnwrap(model.shell)
        drafts.setDraft("written after the new sign-in", for: key)
        await endpoint.release()
        await signOut.value
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(model.isSignedIn)
        XCTAssertTrue(model.shell === shell)
        XCTAssertEqual(drafts.draft(for: key), "written after the new sign-in")
    }

    func testASecondWindowNeverRestartsTheApp() async throws {
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(3600), scope: "workspaces chat")
        let store = StubTokenStore(valid)
        let drafts = ChatDraftStore(fileURL: nil)
        let key = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "new-1")
        let model = try model(try metaOK, session: AuthSession(store: store, endpoint: RevokingEndpoint()), drafts: drafts)
        await model.start()
        let shell = try XCTUnwrap(model.shell)
        drafts.setDraft("unsent", for: key)
        store.failsReads = true // the device was locked meanwhile
        await model.start()
        XCTAssertTrue(model.isSignedIn)
        XCTAssertTrue(model.shell === shell)
        XCTAssertNil(model.sessionNotice)
        XCTAssertEqual(drafts.draft(for: key), "unsent")
    }

    func testAccountDeletionBelongsToOneSignIn() async throws {
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(3600), scope: "workspaces chat")
        let session = AuthSession(store: StubTokenStore(valid), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session)
        XCTAssertNil(model.accountDeletion(), "nobody is signed in yet")
        await model.start()
        let deletion = try XCTUnwrap(model.accountDeletion())
        await model.signOut()
        XCTAssertNil(model.accountDeletion())
        await deletion.refresh()
        guard case .failed(let failure) = deletion.phase else { return XCTFail("expected a refusal, got \(deletion.phase)") }
        XCTAssertEqual(failure.kind, .signedOut, "a store of an ended sign-in reads nothing")
    }

    func testServerHostNamesTheAccountsServer() throws {
        let model = try model(try metaOK)
        XCTAssertEqual(model.serverHost, base.host)
    }

    func testOnlyHTTPSSupportAndPrivacyLinksAreShown() {
        let links = AppLinks(infoDictionary: [
            AppLinks.supportInfoKey: "https://support.example.invalid/help",
            AppLinks.privacyInfoKey: "http://privacy.example.invalid",
        ])
        XCTAssertEqual(links.support, URL(string: "https://support.example.invalid/help"))
        XCTAssertNil(links.privacy, "a non-https page is left out")
        XCTAssertEqual(AppLinks(infoDictionary: [AppLinks.supportInfoKey: "", AppLinks.privacyInfoKey: "  "]), AppLinks())
        XCTAssertEqual(AppLinks(infoDictionary: [:]), AppLinks())
    }

    func testUnreadableStoredSignInKeepsDrafts() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let named = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        drafts.setDraft("typed before the device locked", for: named)
        let session = AuthSession(store: StubTokenStore(nil, failLoad: true), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session, drafts: drafts)
        await model.start()
        XCTAssertEqual(model.sessionNotice, .storedSignInUnreadable)
        XCTAssertEqual(drafts.draft(for: named), "typed before the device locked", "an unreadable restore is not a sign-out")
    }

    func testRelaunchWithAStoredSignInKeepsDrafts() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let named = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        drafts.setDraft("kept across relaunch", for: named)
        let valid = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(3600), scope: "workspaces chat")
        let session = AuthSession(store: StubTokenStore(valid), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session, drafts: drafts)
        await model.start()
        try await Task.sleep(nanoseconds: 100_000_000) // let the session's state updates arrive
        XCTAssertTrue(model.isSignedIn)
        XCTAssertEqual(drafts.draft(for: named), "kept across relaunch")
    }

    func testServerEndedSessionClearsEveryChatDraft() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let unsent = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "\(ChatConversation.newChatPrefix)pending")
        let named = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        let expired = Credentials(accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date(timeIntervalSince1970: 0), scope: "workspaces chat")
        let session = AuthSession(store: StubTokenStore(expired), endpoint: RevokingEndpoint())
        let model = try model(try metaOK, session: session, drafts: drafts)
        await model.start()
        XCTAssertTrue(model.isSignedIn)
        drafts.setDraft("private text of the first account", for: unsent)
        drafts.setDraft("unsent reply in a named chat", for: named)

        _ = try? await session.accessToken() // the server revokes the sign-in
        for _ in 0..<200 where model.isSignedIn {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.isSignedIn)
        XCTAssertEqual(drafts.draft(for: unsent), "", "the next account never sees the new-chat draft")
        XCTAssertEqual(drafts.draft(for: named), "", "no draft survives sign-out")
    }

    func testUnconfiguredBuildReportsSignInNotConfigured() async throws {
        let model = try model(CannedTransport(status: 200, body: try ConformanceFixtures.data("fixtures/http/meta-ok.json")), redirectURI: "")
        await model.refreshServer()
        guard case .ready(let meta, let availability) = model.server else { return XCTFail("got \(model.server)") }
        XCTAssertEqual(meta.contractVersion, "2026-12-03")
        XCTAssertEqual(availability, .notConfigured)
        await model.signIn()
        XCTAssertEqual(model.signInPhase, .idle, "sign-in never starts without a configured client")
        XCTAssertFalse(model.isSignedIn)
    }

    func testConfiguredBuildMakesSignInAvailable() async throws {
        let model = try model(CannedTransport(status: 200, body: try ConformanceFixtures.data("fixtures/http/meta-ok.json")))
        await model.refreshServer()
        guard case .ready(_, .available) = model.server else { return XCTFail("got \(model.server)") }
    }

    func testServerRefusalsReadAsPlainSentences() {
        XCTAssertEqual(
            AppModel.signInFailureMessage(for: SignInError.authorizationDenied("temporarily_unavailable")),
            String(localized: "Sign-in for the Dewee app is paused on this server. Try again later.")
        )
        XCTAssertEqual(
            AppModel.signInFailureMessage(for: RelayError.server(status: 401, code: "invalid_client", message: "", retryAfterSeconds: nil, requestID: "req")),
            String(localized: "This server doesn't accept sign-in from this app yet.")
        )
        XCTAssertEqual(
            AppModel.signInFailureMessage(for: SignInError.callbackMismatch),
            String(localized: "Sign-in could not be completed.")
        )
    }

    func testOfflineAndMissingAPIAndServerErrorsAreDistinct() async throws {
        let offline = try model(CannedTransport(status: 0, body: Data(), failure: URLError(.notConnectedToInternet)))
        await offline.refreshServer()
        guard case .offline(let id) = offline.server else { return XCTFail("got \(offline.server)") }
        XCTAssertFalse(id.isEmpty)

        let missing = try model(CannedTransport(status: 404, body: Data("not found".utf8)))
        await missing.refreshServer()
        guard case .noClientAPI = missing.server else { return XCTFail("got \(missing.server)") }

        let failing = try model(CannedTransport(status: 503, body: Data(#"{"error":{"code":"runtime_unavailable","message":"x"}}"#.utf8)))
        await failing.refreshServer()
        guard case .failed(let code, let requestID) = failing.server else { return XCTFail("got \(failing.server)") }
        XCTAssertEqual(code, "runtime_unavailable")
        XCTAssertNotNil(requestID)
    }

    func testMissingConfigurationIsReportedNotFaked() {
        let model = AppModel.live(infoDictionary: [:])
        XCTAssertEqual(model.server, .misconfigured)
    }

    func testBundledConfigurationIsHTTPSPlaceholder() throws {
        let configuration = try RelayConfiguration(infoDictionary: Bundle.main.infoDictionary ?? [:])
        XCTAssertEqual(configuration.baseURL.scheme, "https")
        XCTAssertFalse(configuration.baseURL.host?.isEmpty ?? true)
        XCTAssertTrue(configuration.baseURL.path.hasSuffix("/api/client/v1"))
    }
}

@MainActor
final class ShellNavigatorTests: XCTestCase {
    func testARouteOpensInItsTabAboveItsFirstScreen() {
        let navigator = ShellNavigator()
        navigator.open(.task(id: "a"))
        XCTAssertEqual(navigator.selection, .tasks)
        navigator.open(.run(id: "b"))
        XCTAssertEqual(navigator.path(in: .tasks).wrappedValue.count, 2, "from the same tab it goes on top")
        navigator.open(.chat(sessionKey: "s"))
        navigator.open(.task(id: "c"))
        XCTAssertEqual(navigator.path(in: .tasks).wrappedValue.count, 1, "from another tab it starts over")
        navigator.leaveWorkspace()
        XCTAssertTrue(ShellTab.allCases.allSatisfy { navigator.path(in: $0).wrappedValue.isEmpty })
        XCTAssertEqual(navigator.selection, .tasks, "the person stays on their tab")
    }

    func testAChosenItemReplacesWhatWasOpenBesideTheList() {
        let navigator = ShellNavigator()
        navigator.selection = .tasks
        XCTAssertNil(navigator.chosen(in: .tasks))
        navigator.choose(.app(.task(id: "a")))
        navigator.open(.run(id: "r"))
        XCTAssertEqual(navigator.chosen(in: .tasks), .app(.task(id: "a")))
        XCTAssertEqual(navigator.pathAboveChosen(in: .tasks).wrappedValue, [.app(.run(id: "r"))])

        navigator.pathAboveChosen(in: .tasks).wrappedValue = []
        XCTAssertEqual(navigator.path(in: .tasks).wrappedValue, [.app(.task(id: "a"))], "Back keeps the chosen task")
        navigator.choose(.app(.task(id: "b")))
        XCTAssertEqual(navigator.path(in: .tasks).wrappedValue, [.app(.task(id: "b"))])
    }

    func testLeavingAWorkspaceKeepsOnlyWhatIsOpenUnderMore() {
        let navigator = ShellNavigator()
        navigator.showsTeamTasks = true
        navigator.choose(.app(.task(id: "a")))
        navigator.choose(.more(.privacy))
        navigator.leaveWorkspace()
        XCTAssertNil(navigator.chosen(in: .tasks))
        XCTAssertEqual(navigator.chosen(in: .more), .more(.privacy))
        XCTAssertFalse(navigator.showsTeamTasks)
    }
}

final class AppResourceTests: XCTestCase {
    func testThemeLoadsSharedTokensFromAppBundle() {
        XCTAssertTrue(Theme.bundled(.main).isFromTokens)
    }

    func testVietnameseLocalizationIsBundled() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "vi", ofType: "lproj"))
        let vi = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(vi.localizedString(forKey: "More", value: nil, table: nil), "Thêm")
        XCTAssertEqual(vi.localizedString(forKey: "Chats", value: nil, table: nil), "Trò chuyện")
        XCTAssertEqual(vi.localizedString(forKey: "Inbox", value: nil, table: nil), "Hộp thư")
        XCTAssertEqual(vi.localizedString(forKey: "Allow and send", value: nil, table: nil), "Cho phép và gửi")
        XCTAssertEqual(vi.localizedString(forKey: "Delete account", value: nil, table: nil), "Xóa tài khoản")
        XCTAssertEqual(vi.localizedString(forKey: "Devices", value: nil, table: nil), "Thiết bị")
    }
}

final class KeychainTokenStoreTests: XCTestCase {
    func testRoundTripUpdateAndClear() throws {
        let store = KeychainTokenStore(service: "com.nextlevelbuilder.dewee.tests", account: UUID().uuidString)
        defer { try? store.clear() }
        XCTAssertNil(try store.load())
        let first = Credentials(accessToken: "dfa_SYNTHETIC_1", refreshToken: "dfr_SYNTHETIC_1", accessTokenExpiresAt: Date(timeIntervalSince1970: 1_000), scope: "workspaces chat")
        try store.save(first)
        XCTAssertEqual(try store.load(), first)
        let second = Credentials(accessToken: "dfa_SYNTHETIC_2", refreshToken: "dfr_SYNTHETIC_2", accessTokenExpiresAt: Date(timeIntervalSince1970: 2_000), scope: "workspaces chat")
        try store.save(second)
        XCTAssertEqual(try store.load(), second)
        try store.clear()
        XCTAssertNil(try store.load())
        XCTAssertNoThrow(try store.clear(), "clearing an empty store is fine")
    }
}
