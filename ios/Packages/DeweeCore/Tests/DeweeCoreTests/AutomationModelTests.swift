import DeweeCore
import DeweeTestSupport
import XCTest

final class AutomationModelTests: XCTestCase {
    private func state(_ file: String) throws -> AutomationState {
        try JSONDecoder().decode(AutomationState.self, from: ConformanceFixtures.data("fixtures/http/\(file)"))
    }

    func testStatusWithSpendAndCategories() throws {
        let state = try state("automation-status-ok.json")
        XCTAssertFalse(state.active)
        XCTAssertNil(state.pausedAt)
        XCTAssertEqual(state.running, 2)
        XCTAssertEqual(state.spend, .init(todayUSD: 1.5, dailyCap: .limit(10), budgetPaused: false))
        XCTAssertEqual(state.categories.map(\.name), ["active_runs", "cron", "later_category"])
    }

    func testAnUnreadCapIsNotUnlimited() throws {
        XCTAssertEqual(try state("automation-status-cap-unknown.json").spend?.dailyCap, .unknown)
        XCTAssertEqual(try state("automation-status-no-cap.json").spend?.dailyCap, .unlimited)
    }

    func testAWriteAnswerHasNoSpend() throws {
        let state = try state("automation-pause-ok.json")
        XCTAssertTrue(state.active)
        XCTAssertNil(state.spend)
        XCTAssertNil(state.running)
        XCTAssertEqual(state.totals.failed, 1)
        XCTAssertNotNil(state.pausedAt)
    }

    func testPermissionIsNeverAssumed() throws {
        XCTAssertThrowsError(try state("automation-status-reject-missing-can-manage.json"))
    }

    func testOtherProvidersMeansTheNamesAreNotTheWholeList() throws {
        func others(_ field: String) throws -> Bool? {
            try JSONDecoder().decode(AIProcessor.self, from: Data(#"{"name":"Example AI"\#(field)}"#.utf8)).otherProviders
        }
        XCTAssertEqual(try others(""), false)
        XCTAssertEqual(try others(#","other_providers":false"#), false)
        XCTAssertEqual(try others(#","other_providers":true"#), true)
        XCTAssertEqual(try others(#","other_providers":"some""#), true, "anything unclear never claims a complete list")
    }

    func testAIProcessorNamesFallbacksAndIsNeverGuessed() throws {
        func processor(_ file: String) throws -> AIProcessor? {
            try JSONDecoder().decode(WorkspaceCapabilities.self, from: ConformanceFixtures.data("fixtures/http/\(file)")).aiProcessor
        }
        XCTAssertEqual(try processor("capabilities-ai-processor.json"), AIProcessor(name: "Example AI", fallbackNames: ["Second AI"]))
        XCTAssertNil(try processor("capabilities-ok.json"))
        let unreadable = #"{"contract_version":"2026-12-29","features":{},"ai_processor":{"name":"A","fallback_names":"B"}}"#
        XCTAssertNil(try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(unreadable.utf8)).aiProcessor)
    }
}
