import DeweeAuth
import DeweeCore
import XCTest

final class SignInScopesTests: XCTestCase {
    func testAServerThatShowedNothingIsAskedOnlyForWhatEveryServerKnows() {
        XCTAssertEqual(SignInScopes.base.map(\.rawValue), ["workspaces", "chat", "work", "usage", "knowledge", "connectors"])
        XCTAssertEqual(SignInScopes.request(offersSearch: false, offersWorkspaceControls: false), SignInScopes.base)
        // A server without search is older than the workspace controls, whatever was remembered of it.
        XCTAssertEqual(SignInScopes.request(offersSearch: false, offersWorkspaceControls: true), SignInScopes.base)
    }

    func testNewerScopesAreAskedForOnceTheServerShowedThem() {
        XCTAssertEqual(SignInScopes.request(offersSearch: true, offersWorkspaceControls: false), SignInScopes.base + [.devices, .search])
        let all = SignInScopes.request(offersSearch: true, offersWorkspaceControls: true)
        XCTAssertEqual(all, SignInScopes.base + [.devices, .search, .workspaceControls])
        XCTAssertEqual(all.last?.rawValue, "workspace_controls")
        XCTAssertNil(SignInScope(rawValue: "computer"), "the phone never asks to be a controlled computer")
    }

    func testAServerIsRememberedOnceItSpokeOfWorkspaceFeatures() throws {
        let suite = "dewee.scopes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func capabilities(_ json: String) throws -> WorkspaceCapabilities {
            try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(json.utf8))
        }
        let known = KnownWorkspaceControls(server: "one.example.invalid", defaults: defaults)
        known.note(try capabilities(#"{"contract_version":"1","features":{}}"#))
        XCTAssertFalse(known.isKnown)
        known.note(try capabilities(#"{"contract_version":"1","features":{},"feature_flags":{"state":"scope_required"}}"#))
        XCTAssertTrue(known.isKnown)
        known.note(try capabilities(#"{"contract_version":"1","features":{}}"#))
        XCTAssertTrue(known.isKnown)
        XCTAssertFalse(KnownWorkspaceControls(server: "two.example.invalid", defaults: defaults).isKnown)
    }

    /// A server can go back to a release without the controls; it must not be asked for them for ever.
    func testAServerThatRefusesAScopeIsAskedForLessNextTime() throws {
        let suite = "dewee.scopes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let known = KnownWorkspaceControls(server: "one.example.invalid", defaults: defaults)
        known.note(try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(
            #"{"contract_version":"1","features":{},"feature_flags":{"state":"on"}}"#.utf8)))
        for other in [SignInError.cancelled, .authorizationDenied("access_denied"), .authorizationDenied("temporarily_unavailable")] {
            known.noteFailedSignIn(other)
            XCTAssertTrue(known.isKnown, "\(other) says nothing about scopes")
        }
        known.noteFailedSignIn(SignInError.authorizationDenied("invalid_scope"))
        XCTAssertFalse(known.isKnown)
    }
}
