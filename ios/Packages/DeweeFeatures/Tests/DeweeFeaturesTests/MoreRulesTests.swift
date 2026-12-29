import DeweeCore
import DeweeFeatures
import XCTest

final class MoreRulesTests: XCTestCase {
    private func context(
        _ states: [String: CapabilityState], role: WorkspaceRole = .owner, flags: CapabilityState = .on
    ) throws -> WorkspaceContext {
        try workspace(QueuedTransport(), role: role, capabilities: WorkspaceCapabilities(
            contractVersion: "1", features: states.mapValues { .init(state: $0) }, featureFlags: .init(state: flags)))
    }

    func testOnlyWhatTheServerOffersIsListed() throws {
        let all: [String: CapabilityState] = [
            "search": .on, "knowledge": .on, "chat": .on, "connectors": .on, "sources": .on, "devbox": .on, "usage": .on,
            "activity": .on, "devices": .on,
        ]
        XCTAssertEqual(MoreEntry.offered(in: try context(all)), MoreEntry.allCases)
        XCTAssertEqual(MoreEntry.offered(in: try context([:], flags: .unsupported)), [])
        for state in [CapabilityState.off, .forbidden, .scopeRequired, .unsupported, .unknown("maybe")] {
            XCTAssertEqual(MoreEntry.offered(in: try context(["usage": state], flags: state)), [], "\(state)")
        }
    }

    func testFeaturesAreForOwnersAndAdmins() throws {
        XCTAssertEqual(MoreEntry.offered(in: try context([:], role: .admin)), [.features])
        for role in [WorkspaceRole.operatorRole, .member, .viewer, .unknown] {
            XCTAssertEqual(MoreEntry.offered(in: try context([:], role: role)), [])
        }
    }

    func testANarrowSignInIsToldApartFromAFeatureThatIsOff() throws {
        XCTAssertEqual(MoreEntry.needingWiderSignIn(in: try context(["usage": .scopeRequired])), [.usage])
        XCTAssertEqual(MoreEntry.needingWiderSignIn(in: try context(["usage": .off, "devices": .forbidden])), [])
        XCTAssertEqual(MoreEntry.needingWiderSignIn(in: try context([:], role: .member, flags: .scopeRequired)), [])
        XCTAssertEqual(MoreEntry.needingWiderSignIn(in: try context([:], role: .owner, flags: .scopeRequired)).map(\.scope), [.workspaceControls])
    }

    func testPlainLineRemovesWhatHidesOrBreaksText() {
        XCTAssertEqual("a\u{202E}b\nc\u{200B}\t".plainLine, "ab c")
        XCTAssertEqual("Tiếng Việt".plainLine, "Tiếng Việt")
        // Pieces that are joined again keep the spaces between them.
        XCTAssertEqual(["báo ", "cáo\u{202E}", " quý"].map(\.withoutHiddenCharacters).joined(), "báo cáo quý")
    }

    func testDiagnosticsHoldOnlyTheNamedFacts() throws {
        var text = DiagnosticsText(
            appVersion: "1.0 (3)", systemVersion: "iOS 17.4", deviceClass: "phone", language: "vi",
            serverHost: "app.example.invalid", serverStatus: "reachable", contractVersion: "2026-12-16", isSignedIn: true,
            role: .admin, capabilities: try context(["chat": .on, "usage": .unknown("Bearer secret")]).capabilities,
            lastRequestID: "req-1_A")
        XCTAssertTrue(text.text.contains("App: Dewee iOS 1.0 (3)"))
        XCTAssertTrue(text.text.contains("chat=on"))
        XCTAssertTrue(text.text.contains("usage=unknown"))
        XCTAssertTrue(text.text.contains("Last failed request: req-1_A"))
        XCTAssertFalse(text.text.contains("secret"), "words a server made up stay out")
        text.lastRequestID = "x\nAuthorization: Bearer t"
        XCTAssertFalse(text.text.contains("Bearer"))
        text.isSignedIn = false
        XCTAssertFalse(text.text.contains("Role"))
        XCTAssertFalse(text.text.contains("Features"))
    }

    func testAConnectorIsHealthyOnlyWhenTheServerSaysSo() throws {
        func health(_ status: String, enabled: Bool = true, reconnect: Bool = false) throws -> ConnectorHealth {
            try JSONDecoder().decode(Connector.self, from: JSONSerialization.data(withJSONObject: [
                "id": "c", "name": "C", "kind": "k", "transport": "t", "enabled": enabled, "status": status,
                "needs_reconnect": reconnect,
            ])).health
        }
        XCTAssertEqual(try health("connected"), .connected)
        XCTAssertEqual(try health("connected", enabled: false), .off)
        XCTAssertEqual(try health("connected", reconnect: true), .needsReconnecting)
        XCTAssertEqual(try health("authorization_required", reconnect: true), .needsConnecting)
        XCTAssertEqual(try health("awaiting_consent"), .needsConsent)
        XCTAssertEqual(try health("inbound_unverifiable"), .receivingUnverified)
        XCTAssertEqual(try health("sparkling"), .unknown)
        XCTAssertTrue(ConnectorHealth.unknown.needsAttention)
        XCTAssertFalse(ConnectorHealth.off.needsAttention)
    }
}
