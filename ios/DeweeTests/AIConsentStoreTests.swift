@testable import Dewee
import XCTest

@MainActor
final class AIConsentStoreTests: XCTestCase {
    func testAnswersAreKeptPerServerAndForgottenTogether() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ai-consent-\(UUID().uuidString)"))
        let staging = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        staging.setAllowed(true, workspaceID: "ws_a")
        let other = AIConsentStore(server: "other.example.invalid", defaults: defaults)
        XCTAssertFalse(other.isAllowed(workspaceID: "ws_a"), "an answer never carries over to another server")
        other.setAllowed(true, workspaceID: "ws_b")

        let relaunched = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"))
        XCTAssertFalse(relaunched.isAllowed(workspaceID: "ws_b"))
        relaunched.removeAll()
        XCTAssertFalse(AIConsentStore(server: "staging.example.invalid", defaults: defaults).isAllowed(workspaceID: "ws_a"))
        XCTAssertFalse(AIConsentStore(server: "other.example.invalid", defaults: defaults).isAllowed(workspaceID: "ws_b"))
    }
}
