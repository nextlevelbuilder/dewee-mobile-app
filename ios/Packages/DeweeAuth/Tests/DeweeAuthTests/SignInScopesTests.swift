import DeweeAuth
import DeweeCore
import XCTest

final class SignInScopesTests: XCTestCase {
    private let everything: Set<SignInScope> = [.workspaceControls, .agents, .activity]

    private func supports(_ json: String) throws -> RelayMeta.Supports {
        try JSONDecoder().decode(RelayMeta.Supports.self, from: Data(json.utf8))
    }

    private func capabilities(_ json: String) throws -> WorkspaceCapabilities {
        try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(json.utf8))
    }

    private func defaults() throws -> UserDefaults {
        let suite = "dewee.scopes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    func testAServerThatShowedNothingIsAskedOnlyForWhatEveryServerKnows() {
        XCTAssertEqual(SignInScopes.base.map(\.rawValue), ["workspaces", "chat", "work", "usage", "knowledge", "connectors"])
        XCTAssertEqual(SignInScopes.request(supports: .none, remembered: []), SignInScopes.base)
        // A server without search is older than the remembered scopes, whatever was remembered of it.
        XCTAssertEqual(SignInScopes.request(supports: .none, remembered: everything), SignInScopes.base)
    }

    /// Such a server refuses the whole sign-in with `invalid_scope` over any one of the newer scopes.
    func testAnOlderServerIsNeverAskedForAScopeItDoesNotKnow() throws {
        let older = try supports(#"{"session_run_status":true,"workspace_search":true,"collab":true}"#)
        XCTAssertEqual(SignInScopes.request(supports: older, remembered: []), SignInScopes.base + [.devices, .search])
        let off = try supports(
            #"{"workspace_search":true,"setup_actions":false,"devbox":"true","devbox_control":1,"collab_mobile":null}"#)
        XCTAssertEqual(SignInScopes.request(supports: off, remembered: []), SignInScopes.base + [.devices, .search])
    }

    func testScopesAreAskedForOnceMetaNamesThem() throws {
        let newest = try supports(
            #"{"workspace_search":true,"setup_actions":true,"devbox":true,"devbox_control":true,"collab_mobile":true}"#)
        XCTAssertEqual(
            SignInScopes.request(supports: newest, remembered: []).map(\.rawValue),
            SignInScopes.base.map(\.rawValue) + ["devices", "search", "actions", "devbox", "devbox_control", "collab"])
        let readOnly = try supports(#"{"devbox":true}"#)
        XCTAssertEqual(SignInScopes.request(supports: readOnly, remembered: []), SignInScopes.base + [.devbox])
        let controlAlone = try supports(#"{"devbox_control":true}"#)
        XCTAssertEqual(SignInScopes.request(supports: controlAlone, remembered: []), SignInScopes.base)
        XCTAssertNil(SignInScope(rawValue: "computer"), "the phone never asks to be a controlled computer")
    }

    func testTheWriteScopesAreAskedForOnlyWhereMetaNamesThem() throws {
        let writes = try supports(#"{"knowledge_write":true}"#)
        XCTAssertEqual(SignInScopes.request(supports: writes, remembered: []), SignInScopes.base + [.knowledgeWrite])
        XCTAssertEqual(SignInScope.knowledgeWrite.rawValue, "knowledge_write")
        let caps = try supports(#"{"usage_write":true}"#)
        XCTAssertEqual(SignInScopes.request(supports: caps, remembered: []), SignInScopes.base + [.usageWrite])
        XCTAssertTrue(SignInScopes.base.contains(.usage), "usage_write is only granted together with usage")
        XCTAssertEqual(SignInScope.usageWrite.rawValue, "usage_write")
        let off = try supports(#"{"knowledge_write":"true"}"#)
        XCTAssertEqual(SignInScopes.request(supports: off, remembered: []), SignInScopes.base)
    }

    func testAServerThatCanPauseIsAskedForTheScopeThatPausingNeeds() throws {
        let first = try supports(#"{"workspace_search":true,"automation_controls":true}"#)
        XCTAssertEqual(
            SignInScopes.request(supports: first, remembered: []),
            SignInScopes.base + [.devices, .search, .workspaceControls])
        XCTAssertEqual(
            SignInScopes.request(supports: first, remembered: [.workspaceControls]).filter { $0 == .workspaceControls }.count, 1)
    }

    func testRememberedScopesAreAskedForOnceTheServerShowedThem() throws {
        let search = try supports(#"{"workspace_search":true}"#)
        XCTAssertEqual(
            SignInScopes.request(supports: search, remembered: everything).map(\.rawValue),
            SignInScopes.base.map(\.rawValue) + ["devices", "search", "workspace_controls", "agents", "activity"])
    }

    func testAServerIsRememberedOnceItSpokeOfAFeature() throws {
        let defaults = try defaults()
        let known = KnownServerScopes(server: "one.example.invalid", defaults: defaults)
        known.note(try capabilities(#"{"contract_version":"1","features":{}}"#))
        XCTAssertEqual(known.scopes, [])
        // A state this build cannot read shows nothing, the same as on Android.
        known.note(try capabilities(
            #"{"contract_version":"1","features":{"agents":{"state":"something_new"},"activity":{"state":"on","reason":"new"}}}"#))
        XCTAssertEqual(known.scopes, [])
        known.note(try capabilities(#"{"contract_version":"1","features":{},"feature_flags":{"state":"scope_required"}}"#))
        XCTAssertEqual(known.scopes, [.workspaceControls])
        known.note(try capabilities(
            #"{"contract_version":"1","features":{"agents":{"state":"off"},"activity":{"state":"scope_required"}}}"#))
        XCTAssertEqual(known.scopes, everything)
        known.note(try capabilities(#"{"contract_version":"1","features":{}}"#))
        XCTAssertEqual(known.scopes, everything)
        XCTAssertEqual(KnownServerScopes(server: "two.example.invalid", defaults: defaults).scopes, [])
    }

    /// What an earlier version of the app remembered still counts.
    func testTheRememberedWorkspaceControlsSurviveAnUpdate() throws {
        let defaults = try defaults()
        defaults.set(true, forKey: "dewee.server.workspaceControls.one.example.invalid")
        XCTAssertEqual(KnownServerScopes(server: "One.example.invalid", defaults: defaults).scopes, [.workspaceControls])
    }

    /// A server can go back to a release without a feature; it must not be asked for its scope for ever.
    func testAServerThatRefusesAScopeIsAskedForLessNextTime() throws {
        let known = KnownServerScopes(server: "one.example.invalid", defaults: try defaults())
        known.note(try capabilities(
            #"{"contract_version":"1","features":{"agents":{"state":"on"}},"feature_flags":{"state":"on"}}"#))
        for other in [SignInError.cancelled, .authorizationDenied("access_denied"), .authorizationDenied("temporarily_unavailable")] {
            known.noteFailedSignIn(other)
            XCTAssertEqual(known.scopes, [.workspaceControls, .agents], "\(other) says nothing about scopes")
        }
        known.noteFailedSignIn(SignInError.authorizationDenied("invalid_scope"))
        XCTAssertEqual(known.scopes, [])
    }
}
