import DeweeCore
import DeweeTestSupport
import XCTest

final class RelayModelDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ fixture: String) throws -> T {
        try JSONDecoder().decode(type, from: ConformanceFixtures.data(fixture))
    }

    func testMetaDecodesCurrentServer() throws {
        let meta = try decode(RelayMeta.self, "fixtures/http/meta-ok.json")
        XCTAssertEqual(meta.contractVersion, "2026-12-03")
        XCTAssertEqual(meta.signIn.authorizePath, "/oauth/client/authorize")
        XCTAssertTrue(meta.supports.sessionRunStatus)
        XCTAssertFalse(meta.supports.runsContinueAfterDisconnect)
        XCTAssertTrue(meta.supports.chatAttachments)
        XCTAssertEqual(meta.consoleOrigin?.host, "console.synthetic.example")
    }

    func testOlderServerReadsMissingSupportsAsUnsupported() throws {
        let meta = try decode(RelayMeta.self, "fixtures/http/meta-older-server.json")
        XCTAssertEqual(meta.supports, .none)
        XCTAssertNil(meta.consoleOrigin)
    }

    func testMetaIgnoresUnknownFields() throws {
        let meta = try decode(RelayMeta.self, "fixtures/http/meta-unknown-optional-field.json")
        XCTAssertEqual(meta.supports, .none)
        XCTAssertEqual(meta.signIn.authorizePath, "/oauth/client/authorize")
    }

    func testNewerSupportsEntriesCountOnlyWhenTrue() throws {
        let keys = ["session_last_run", "setup_actions", "devbox", "devbox_control", "collab", "collab_mobile", "automation_controls"]
        func read(_ supports: RelayMeta.Supports) -> [Bool] {
            [supports.sessionLastRun, supports.setupActions, supports.devbox, supports.devboxControl,
             supports.collab, supports.collabMobile, supports.automationControls]
        }
        XCTAssertEqual(read(.none), Array(repeating: false, count: keys.count))
        for (index, key) in keys.enumerated() {
            let supports = try JSONDecoder().decode(RelayMeta.Supports.self, from: Data("{\"\(key)\":true}".utf8))
            XCTAssertEqual(read(supports), keys.indices.map { $0 == index }, key)
        }
    }

    func testNewerCapabilityGroupsAreReadByTheirWireNames() throws {
        let json = #"{"contract_version":"1","features":{"actions":{"state":"on"},"devbox":{"state":"on"},"devbox_control":{"state":"scope_required"},"sources":{"state":"off"},"collab":{"state":"on","children":{"agent_adapter":{"state":"on"}}}}}"#
        let capabilities = try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(json.utf8))
        XCTAssertEqual(capabilities.state(of: .actions), .on)
        XCTAssertEqual(capabilities.state(of: .devbox), .on)
        XCTAssertEqual(capabilities.state(of: .devboxControl), .scopeRequired)
        XCTAssertEqual(capabilities.state(of: .sources), .off)
        XCTAssertEqual(capabilities.state(of: .collab, child: "agent_adapter"), .on)
    }

    func testMetaRejectsNonHTTPSConsoleOriginAndNonBooleanSupports() throws {
        let json = #"{"contract_version":"x","sign_in":{"authorize_path":"/a"},"console_origin":"http://evil.example.invalid","supports":{"chat_attachments":"yes"}}"#
        let meta = try JSONDecoder().decode(RelayMeta.self, from: Data(json.utf8))
        XCTAssertNil(meta.consoleOrigin)
        XCTAssertFalse(meta.supports.chatAttachments)
    }

    func testMetaWithoutRequiredFieldsFailsToDecode() {
        XCTAssertThrowsError(try JSONDecoder().decode(RelayMeta.self, from: Data(#"{"sign_in":{}}"#.utf8)))
    }

    func testWorkspacesDecodeIncludingEmptyList() throws {
        let list = try decode(WorkspaceList.self, "fixtures/http/workspaces-ok.json")
        XCTAssertEqual(list.workspaces.map(\.id), ["ws_synthetic_0001", "ws_synthetic_0002"])
        XCTAssertEqual(list.workspaces[1].name, "Nhóm Thử Nghiệm")
        XCTAssertTrue(try decode(WorkspaceList.self, "fixtures/http/workspaces-empty.json").workspaces.isEmpty)
    }

    func testCapabilitiesMapEveryState() throws {
        let caps = try decode(WorkspaceCapabilities.self, "fixtures/http/capabilities-ok.json")
        XCTAssertEqual(caps.state(of: "chat"), .on)
        XCTAssertTrue(caps.state(of: "chat").isUsable)
        XCTAssertEqual(caps.state(of: "work"), .scopeRequired)
        XCTAssertEqual(caps.state(of: "usage"), .off)
        XCTAssertEqual(caps.state(of: "knowledge"), .unsupported)
        XCTAssertEqual(caps.state(of: "activity"), .forbidden)
        XCTAssertEqual(caps.state(of: "not_reported"), .unsupported)
        XCTAssertFalse(caps.state(of: "not_reported").isUsable)
    }

    func testCapabilitiesFailClosedOnUnknownStateAndIgnoreUnknownGroups() throws {
        let unknown = try decode(WorkspaceCapabilities.self, "fixtures/http/capabilities-reject-unknown-state.json")
        XCTAssertEqual(unknown.state(of: "chat"), .unknown("enabled_for_everyone"))
        XCTAssertFalse(unknown.state(of: "chat").isUsable)
        let extra = try decode(WorkspaceCapabilities.self, "fixtures/http/capabilities-unknown-group.json")
        XCTAssertEqual(extra.state(of: "chat"), .on)
        XCTAssertEqual(extra.state(of: "future_group"), .off)
    }

    func testErrorEnvelopesDecode() throws {
        let limited = try decode(RelayErrorEnvelope.self, "fixtures/http/error-rate-limited.json")
        XCTAssertEqual(limited.error, .init(code: "rate_limited", message: "Synthetic: too many requests.", retryAfterSeconds: 30))
        let replay = try decode(RelayErrorEnvelope.self, "fixtures/http/error-refresh-replay-revoked.json")
        XCTAssertEqual(replay.error.code, "token_revoked")
        XCTAssertNil(replay.error.retryAfterSeconds)
    }

    func testAConsoleOriginThatIsNotABareHTTPSOriginIsDropped() throws {
        for name in ["with-path", "plain-http", "loopback-http"] {
            XCTAssertNil(try decode(RelayMeta.self, "fixtures/http/meta-reject-console-origin-\(name).json").consoleOrigin, name)
        }
        func origin(_ text: String) throws -> URL? {
            let body: [String: Any] = [
                "contract_version": "1", "sign_in": ["authorize_path": "/a"], "console_origin": text,
            ]
            return try JSONDecoder().decode(RelayMeta.self, from: JSONSerialization.data(withJSONObject: body)).consoleOrigin
        }
        for text in ["https://u:p@console.example", "https://console.example?x=1", "https://console.example#x", "https://", ""] {
            XCTAssertNil(try origin(text), text)
        }
        XCTAssertEqual(try origin("https://console.example:8443")?.absoluteString, "https://console.example:8443")
    }
}
