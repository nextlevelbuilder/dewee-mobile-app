import DeweeCore
import DeweeTestSupport
import XCTest

final class RelayModelDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ fixture: String) throws -> T {
        try JSONDecoder().decode(type, from: ConformanceFixtures.data(fixture))
    }

    func testMetaDecodesCurrentServerWithoutMobileSignIn() throws {
        let meta = try decode(RelayMeta.self, "relay/meta.json")
        XCTAssertEqual(meta.contractVersion, "2026-12-03")
        XCTAssertEqual(meta.signIn.authorizePath, "/oauth/client/authorize")
        XCTAssertTrue(meta.supports.sessionRunStatus)
        XCTAssertFalse(meta.supports.chatAttachments)
        XCTAssertEqual(meta.consoleOrigin?.host, "console.staging.example.invalid")
        XCTAssertFalse(meta.advertisesMobileSignIn(clientID: "dewee-ios"))
        XCTAssertFalse(meta.advertisesMobileSignIn(clientID: ""))
    }

    func testMetaIgnoresUnknownFieldsAndReadsMissingSupportsAsUnsupported() throws {
        let meta = try decode(RelayMeta.self, "relay/meta-unknown-fields.json")
        XCTAssertEqual(meta.supports, .none)
        XCTAssertNil(meta.consoleOrigin)
        XCTAssertTrue(meta.signIn.mobileClients.isEmpty)
    }

    func testMetaRejectsNonHTTPSConsoleOriginAndNonBooleanSupports() throws {
        let json = #"{"contract_version":"x","sign_in":{"authorize_path":"/a"},"console_origin":"http://evil.example.invalid","supports":{"chat_attachments":"yes"}}"#
        let meta = try JSONDecoder().decode(RelayMeta.self, from: Data(json.utf8))
        XCTAssertNil(meta.consoleOrigin)
        XCTAssertFalse(meta.supports.chatAttachments)
    }

    func testProposedMobileSignInIsOnlyAvailableForAListedClient() throws {
        let meta = try decode(RelayMeta.self, "relay/meta-mobile-sign-in.proposed.json")
        XCTAssertTrue(meta.advertisesMobileSignIn(clientID: "dewee-ios"))
        XCTAssertFalse(meta.advertisesMobileSignIn(clientID: "dewee-desktop"))
        XCTAssertFalse(meta.advertisesMobileSignIn(clientID: ""))
    }

    func testMetaWithoutRequiredFieldsFailsToDecode() {
        XCTAssertThrowsError(try JSONDecoder().decode(RelayMeta.self, from: Data(#"{"sign_in":{}}"#.utf8)))
    }

    func testWorkspacesDecodeWithUnknownFields() throws {
        let list = try decode(WorkspaceList.self, "relay/workspaces.json")
        XCTAssertEqual(list.workspaces.map(\.id), ["ws_synthetic_alpha", "ws_synthetic_beta"])
        XCTAssertEqual(list.workspaces[1].name, "Không gian Beta")
    }

    func testCapabilitiesFailClosedOnUnknownStates() throws {
        let caps = try decode(WorkspaceCapabilities.self, "relay/capabilities.json")
        XCTAssertEqual(caps.state(of: "chat"), .on)
        XCTAssertTrue(caps.state(of: "chat").isUsable)
        XCTAssertEqual(caps.state(of: "work"), .off)
        XCTAssertEqual(caps.state(of: "usage"), .scopeRequired)
        XCTAssertEqual(caps.state(of: "knowledge"), .forbidden)
        XCTAssertEqual(caps.state(of: "activity"), .unsupported)
        XCTAssertEqual(caps.state(of: "connectors"), .unknown("teleport"))
        XCTAssertFalse(caps.state(of: "connectors").isUsable)
        XCTAssertEqual(caps.state(of: "not_reported"), .unsupported)
        XCTAssertFalse(caps.state(of: "not_reported").isUsable)
    }

    func testErrorEnvelopeDecodes() throws {
        let envelope = try decode(RelayErrorEnvelope.self, "relay/error-envelope.json")
        XCTAssertEqual(envelope.error, .init(code: "rate_limited", message: "Too many requests.", retryAfterSeconds: 12))
    }
}
