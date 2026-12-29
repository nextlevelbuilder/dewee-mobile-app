import DeweeCore
import DeweeTestSupport
import XCTest

final class AgentAndIntegrationModelTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: ConformanceFixtures.data("fixtures/http/\(name).json"))
    }

    func testAChangeIsDoneOrWaiting() throws {
        XCTAssertEqual(try decode(AgentChangeAnswer.self, "agent-create-ok"), .done(oversightHash: nil))
        XCTAssertEqual(try decode(AgentChangeAnswer.self, "agent-oversight-ok"), .done(oversightHash: "h-synthetic-1"))
        guard case .waiting(let approval) = try decode(AgentChangeAnswer.self, "agent-create-pending") else {
            return XCTFail("not waiting")
        }
        XCTAssertEqual(approval.approvalID, "apr_synthetic_1")
        XCTAssertEqual(approval.caseID, "00000000-0000-4000-8000-000000000002")
        XCTAssertTrue(approval.selfDecided)
        XCTAssertFalse(approval.denyOnly)
        XCTAssertThrowsError(try decode(AgentChangeAnswer.self, "agent-change-pending-reject-missing-id"))
        XCTAssertThrowsError(try JSONDecoder().decode(AgentChangeAnswer.self, from: Data("{}".utf8)))
    }

    func testOnlyACaseIDIsTakenFromAnApprovalPath() throws {
        let body = #"{"approval":{"status":"pending","approval_id":"a","interaction_path":"https://evil.example/x"}}"#
        guard case .waiting(let approval) = try JSONDecoder().decode(AgentChangeAnswer.self, from: Data(body.utf8)) else {
            return XCTFail("not waiting")
        }
        XCTAssertNil(approval.caseID)
    }

    func testAPreviewReportsBothPolicies() throws {
        let preview = try decode(ToolPolicyPreview.self, "agent-tools-preview")
        XCTAssertEqual(preview.version, "v-synthetic-1")
        XCTAssertEqual(preview.current.deny, [])
        XCTAssertEqual(preview.result.deny, ["group:web"])
    }

    func testConnectorSkillsAndGoogle() throws {
        XCTAssertTrue(try decode(ConnectorEnvelope.self, "connector-ok").connector.needsReconnect)
        XCTAssertTrue(try decode(ConnectorReconnect.self, "connector-reconnect-ok").handoffURL.hasPrefix("https://"))
        let skills = try decode(InstalledList.self, "installed-skills-ok")
        XCTAssertEqual(skills.items.items.map(\.status), ["active", "disabled"])
        XCTAssertFalse(skills.isPartial)
        let google = try decode(GoogleStatus.self, "google-status-ok")
        XCTAssertEqual(google.personal?.status, .pendingConfirmation)
        XCTAssertEqual(google.connectableProducts, [.calendar, .sheets])
        XCTAssertTrue(try decode(GoogleConnectStart.self, "google-connect-ok").authorizationURL.hasPrefix("https://"))
        XCTAssertFalse(try decode(GoogleSheetPickStart.self, "google-sheet-pick-ok").pickID.isEmpty)
        XCTAssertEqual(try decode(GoogleSheetPickStatus.self, "google-sheet-pick-status-completed").status, .completed)
    }

    func testSourcesEventsAndRows() throws {
        let sources = try decode(SourceBindingList.self, "source-bindings-ok")
        XCTAssertEqual(sources.bindings.items.map(\.kind), [.calendar, .table])
        XCTAssertEqual(sources.bindings.items.last?.ownerName, "Lan")
        let events = try decode(SourceEvents.self, "source-events-ok")
        XCTAssertEqual(events.events.items.map(\.allDay), [false, true])
        XCTAssertEqual(events.events.items.last?.startText, "2027-01-01")
        let rows = try decode(SourceRows.self, "source-rows-ok")
        XCTAssertEqual(rows.totalRows, 2)
        XCTAssertEqual(rows.rows.count, 2)
    }

    func testActivityAndEntities() throws {
        let page = try decode(ActivityPage.self, "activity-ok")
        XCTAssertEqual(page.rows.items.map(\.outcome), [.succeeded, .denied])
        XCTAssertEqual(page.nextCursor, "c-synthetic")
        XCTAssertNotNil(page.rows.items.last?.traceID)
        XCTAssertEqual(try decode(KnowledgeEntityList.self, "knowledge-entities-ok").entities.items.count, 2)
    }
}
