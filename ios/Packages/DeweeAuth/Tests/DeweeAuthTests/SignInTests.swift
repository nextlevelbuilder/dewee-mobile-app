import DeweeCore
@testable import DeweeAuth
import DeweeTestSupport
import XCTest
#if canImport(Security)
import Security
#endif

#if canImport(CryptoKit) && canImport(Security)
final class PKCETests: XCTestCase {
    func testRFC7636AppendixBVector() throws {
        let pkce = try PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertEqual(pkce.method, "S256")
    }

    func testGeneratedVerifiersAreValidAndUnique() throws {
        let a = try PKCE.generate()
        let b = try PKCE.generate()
        XCTAssertEqual(a.verifier.count, 43)
        XCTAssertNotEqual(a.verifier, b.verifier)
        XCTAssertNoThrow(try PKCE(verifier: a.verifier))
        XCTAssertFalse(a.challenge.contains("="))
    }

    func testInvalidVerifiersAreRejected() {
        XCTAssertThrowsError(try PKCE(verifier: String(repeating: "a", count: 42)))
        XCTAssertThrowsError(try PKCE(verifier: String(repeating: "a", count: 129)))
        XCTAssertThrowsError(try PKCE(verifier: String(repeating: "a", count: 42) + "+"))
    }
}
#endif

final class SignInFlowTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!
    private let redirect = "https://sso.staging.example.invalid/mobile/callback"

    private func meta(_ fixture: String) throws -> RelayMeta {
        try JSONDecoder().decode(RelayMeta.self, from: ConformanceFixtures.data(fixture))
    }

    private func flow(
        clientID: String = "dewee-ios", redirectURI: String? = nil, authenticator: ScriptedAuthenticator? = nil
    ) -> SignInFlow {
        SignInFlow(
            relayBaseURL: base, clientID: clientID, redirectURI: redirectURI ?? redirect,
            authenticator: authenticator ?? ScriptedAuthenticator { _ in URL(string: "https://unused.invalid")! },
            endpoint: RotatingRelay(initialRefreshToken: "dfr_initial")
        )
    }

    func testAvailabilityFollowsTheBuildConfiguration() {
        XCTAssertEqual(flow().availability, .available(redirectURI: URL(string: redirect)!))
        XCTAssertEqual(flow(clientID: "").availability, .notConfigured)
        XCTAssertEqual(flow(redirectURI: "").availability, .notConfigured)
        XCTAssertEqual(flow(redirectURI: "dewee://callback").availability, .notConfigured, "no custom-scheme fallback")
    }

    #if canImport(CryptoKit) && canImport(Security)
    func testUnavailableFlowRefusesToRun() async throws {
        do {
            _ = try await flow(clientID: "").run(meta: try meta("fixtures/http/meta-ok.json"), scopes: SignInScopes.base)
            XCTFail("expected unavailable")
        } catch {
            XCTAssertEqual(error as? SignInError, .unavailable)
        }
    }

    func testAuthorizeURLCarriesPKCEAndState() throws {
        let pkce = try PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let url = try flow().authorizeURL(meta: try meta("fixtures/http/meta-ok.json"), redirectURI: URL(string: redirect)!, pkce: pkce, state: "st", scopes: SignInScopes.base + [.workspaceControls])
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "relay.staging.example.invalid")
        XCTAssertEqual(components.path, "/oauth/client/authorize")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["code_challenge"], "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["redirect_uri"], redirect)
        XCTAssertEqual(query["state"], "st")
        XCTAssertEqual(query["scope"], "workspaces chat work usage knowledge connectors workspace_controls")
        XCTAssertNil(query["code_verifier"], "the verifier never leaves the device before the exchange")
    }
    #endif

    func testCallbackValidation() throws {
        let redirectURL = URL(string: redirect)!
        func code(_ callback: String) throws -> String {
            try SignInFlow.authorizationCode(from: URL(string: callback)!, redirectURI: redirectURL, expectedState: "good")
        }
        XCTAssertEqual(try code("\(redirect)?code=dfc_SYNTHETIC&state=good"), "dfc_SYNTHETIC")
        XCTAssertThrowsError(try code("\(redirect)?code=dfc_SYNTHETIC&state=evil")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertThrowsError(try code("\(redirect)?code=a&state=good&state=good")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertThrowsError(try code("https://evil.example.invalid/mobile/callback?code=a&state=good")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertThrowsError(try code("\(redirect)?error=access_denied&state=good")) { XCTAssertEqual($0 as? SignInError, .authorizationDenied("access_denied")) }
        XCTAssertThrowsError(try code("\(redirect)?error=access_denied&state=bad")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertEqual(try code("\(redirect)?code=X&state=good"), "X")
        for strict in [
            "https://SSO.staging.example.invalid/mobile/callback?code=X&state=good",
            "https://sso.staging.example.invalid:443/mobile/callback?code=X&state=good",
            "https://sso.staging.example.invalid/mobile%2Fcallback?code=X&state=good",
            "\(redirect)?code=X&state=good#frag",
            "\(redirect)?code=X",
            redirect,
            "https://user@sso.staging.example.invalid/mobile/callback?code=X&state=good",
            "\(redirect)/?code=X&state=good",
            "\(redirect)#frag?code=X&state=good",
        ] {
            XCTAssertThrowsError(try code(strict), strict) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        }
        XCTAssertThrowsError(try code("\(redirect)?error=access_denied&code=X&state=good")) {
            XCTAssertEqual($0 as? SignInError, .authorizationDenied("access_denied"))
        }
        XCTAssertThrowsError(try code("\(redirect)?error=a&error=b&code=X&state=good")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertThrowsError(try code("\(redirect)?code=X&code=Y&state=good")) { XCTAssertEqual($0 as? SignInError, .callbackMismatch) }
        XCTAssertThrowsError(try code("\(redirect)?error=temporarily_unavailable&state=good")) {
            XCTAssertEqual($0 as? SignInError, .authorizationDenied("temporarily_unavailable"))
        }
    }

    func testStateComparisonIsExact() {
        XCTAssertTrue(SignInFlow.constantTimeEquals("abc", "abc"))
        XCTAssertFalse(SignInFlow.constantTimeEquals("abc", "abd"))
        XCTAssertFalse(SignInFlow.constantTimeEquals("abc", "abcd"))
        XCTAssertFalse(SignInFlow.constantTimeEquals("", "a"))
    }

    #if canImport(CryptoKit) && canImport(Security)
    func testConfiguredBuildRunsFullFlowAgainstScriptedBrowser() async throws {
        let authenticator = ScriptedAuthenticator { authorizeURL in
            let state = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: "https://sso.staging.example.invalid/mobile/callback?code=dfc_SYNTHETIC&state=\(state)")!
        }
        let grant = try await flow(authenticator: authenticator).run(meta: try meta("fixtures/http/meta-ok.json"), scopes: SignInScopes.base)
        XCTAssertEqual(grant.accessToken, "dfa_exchanged")
    }
    #endif
}

final class SessionScopeTests: XCTestCase {
    func testSwitchingInvalidatesEarlierScopes() async throws {
        let controller = SessionScopeController()
        let first = await controller.activate(accountID: "acct", workspaceID: "ws_a")
        let isFirstCurrent = await controller.isCurrent(first)
        XCTAssertTrue(isFirstCurrent)
        let second = await controller.activate(accountID: "acct", workspaceID: "ws_b")
        let stale = await controller.isCurrent(first)
        XCTAssertFalse(stale)
        let again = await controller.activate(accountID: "acct", workspaceID: "ws_b")
        XCTAssertNotEqual(second, again, "re-entering the same workspace still starts a new generation")
        await controller.end(second)
        let survives = await controller.isCurrent(again)
        XCTAssertTrue(survives, "ending an old scope leaves the newer one alone")
        await controller.end()
        let ended = await controller.isCurrent(again)
        XCTAssertFalse(ended)
    }

    func testResultLandingAfterSwitchIsDropped() async throws {
        let controller = SessionScopeController()
        let scope = await controller.activate(accountID: "acct_1", workspaceID: "ws")
        let result = try await controller.run(in: scope) { () async throws -> String in
            await controller.activate(accountID: "acct_2", workspaceID: "ws")
            return "previous account data"
        }
        XCTAssertNil(result)
        let current = await controller.current
        let live = try await controller.run(in: try XCTUnwrap(current)) { "fresh" }
        XCTAssertEqual(live, "fresh")
    }
}

#if canImport(Security)
final class KeychainAttributeTests: XCTestCase {
    func testStoreUsesDeviceOnlyAfterFirstUnlockAndNoSync() {
        let attributes = KeychainTokenStore.protectionAttributes
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertEqual(attributes[kSecAttrSynchronizable as String] as? Bool, false)
        let identity = KeychainTokenStore().identityQuery
        XCTAssertEqual(identity[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(identity[kSecUseDataProtectionKeychain as String] as? Bool, true)
    }
}
#endif
