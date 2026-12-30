@testable import Dewee
import DeweeCore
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

    func testAProcessorNotYetAgreedToIsAskedAbout() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ai-consent-\(UUID().uuidString)"))
        let store = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        store.setAllowed(true, workspaceID: "ws_a")
        // A yes given while nobody was named says nothing about who is named later.
        store.note(AIProcessor(name: "Anthropic"), workspaceID: "ws_a")
        XCTAssertFalse(store.isAllowed(workspaceID: "ws_a"))
        store.setAllowed(true, workspaceID: "ws_a")

        let relaunched = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        relaunched.note(AIProcessor(name: "Anthropic"), workspaceID: "ws_a")
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"))
        relaunched.note(AIProcessor(name: "Anthropic", fallbackNames: ["OpenAI"]), workspaceID: "ws_a")
        XCTAssertFalse(relaunched.isAllowed(workspaceID: "ws_a"))
        relaunched.setAllowed(true, workspaceID: "ws_a")
        relaunched.note(AIProcessor(name: "OpenAI"), workspaceID: "ws_a")
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"), "both were agreed to")

        relaunched.note(AIProcessor(name: "OpenAI", otherProviders: true), workspaceID: "ws_a")
        XCTAssertFalse(relaunched.isAllowed(workspaceID: "ws_a"))
        relaunched.setAllowed(true, workspaceID: "ws_a")
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"))

        // An answer that names nobody takes nothing away, and taking the yes back forgets the names.
        relaunched.note(nil, workspaceID: "ws_a")
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"))
        relaunched.setAllowed(false, workspaceID: "ws_a")
        XCTAssertEqual(defaults.stringArray(forKey: AIConsentStore.defaultsKey) ?? [], [])
    }
}
