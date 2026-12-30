import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class SpendCapEditorTests: XCTestCase {
    private let id = "7b0f7a34-52c1-4b8e-9d55-0c1f6f2a9d10"
    private let list = "GET usage/caps"
    private let create = "POST usage/caps"
    private var update: String { "PATCH usage/caps/\(id)" }
    private var remove: String { "DELETE usage/caps/\(id)" }

    private func policy(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "id": id, "agent_id": NSNull(), "provider_id": NSNull(), "provider_type": NSNull(), "model_id": NSNull(),
            "run_origin": NSNull(), "window": "month", "max_tokens": 1000, "max_cost_micros": 12_500_000,
            "source": "manual", "enabled": true, "priority": 0, "created_at": "2026-12-20T10:00:00Z",
            "updated_at": "2026-12-20T10:00:00Z",
        ].merging(changes) { $1 }
    }

    private func caps(_ policies: [[String: Any]]) -> QueuedTransport.Answer {
        .json(200, ["policies": policies, "utilization": [[String: Any]]()])
    }

    private func cap(_ changes: [String: Any] = [:]) throws -> UsageCapPolicy {
        try JSONDecoder().decode(UsageCapPolicy.self, from: JSONSerialization.data(withJSONObject: policy(changes)))
    }

    private func editor(_ transport: QueuedTransport, _ cap: UsageCapPolicy?, separator: String = ".") throws -> SpendCapEditor {
        SpendCapEditor(try workspace(transport), cap: cap, decimalSeparator: separator) {}
    }

    func testANewCapCarriesOnlyTheTypedLimits() async throws {
        let transport = QueuedTransport()
        transport.on(create, .json(201, ["policy": policy()]))
        let editor = try editor(transport, nil, separator: ",")
        editor.cost = "12,5"
        await editor.save()
        XCTAssertTrue(editor.isDone)
        let body = try XCTUnwrap(transport.requests(create).first).jsonBody
        XCTAssertEqual(Set(body.keys), ["window", "max_cost_micros", "enabled"])
        XCTAssertEqual(body["max_cost_micros"] as? Int, 12_500_000)
        XCTAssertEqual(body["window"] as? String, "month")
    }

    func testWhatIsNotAnAmountAboveZeroIsNotSent() async throws {
        let transport = QueuedTransport()
        for (cost, tokens) in [("", ""), ("0", ""), ("1,000", ""), ("-1", ""), ("1.1234567", ""), ("", "1.5"), ("abc", "5")] {
            let editor = try editor(transport, nil)
            editor.cost = cost
            editor.tokens = tokens
            await editor.save()
            XCTAssertEqual(editor.problem, .invalid, "\(cost) \(tokens)")
        }
        XCTAssertTrue(transport.requests(create).isEmpty)
    }

    func testAnUnknownCreateIsNeverSentAgain() async throws {
        let transport = QueuedTransport()
        transport.on(create, .fail(.timedOut))
        let editor = try editor(transport, nil)
        editor.tokens = "10"
        await editor.save()
        XCTAssertEqual(editor.problem, .createUnknown)
        XCTAssertFalse(editor.canSend)
        await editor.save()
        XCTAssertEqual(transport.requests(create).count, 1)
    }

    func testAChangeSendsOnlyWhatMovedAndClearsWithNull() async throws {
        let transport = QueuedTransport()
        transport.on(list, caps([policy()]))
        transport.on(update, .json(200, ["policy": policy()]))
        let editor = try editor(transport, cap())
        XCTAssertEqual(editor.cost, "12.5")
        XCTAssertEqual(editor.tokens, "1000")
        editor.tokens = ""
        editor.isOn = false
        await editor.save()
        XCTAssertTrue(editor.isDone)
        let body = try XCTUnwrap(transport.requests(update).first).jsonBody
        XCTAssertEqual(Set(body.keys), ["max_tokens", "enabled"])
        XCTAssertTrue(body["max_tokens"] is NSNull)
        XCTAssertEqual(body["enabled"] as? Bool, false)
    }

    func testACapThatMovedIsShownAndNothingIsSent() async throws {
        let transport = QueuedTransport()
        transport.on(list, caps([policy(["max_tokens": 5, "updated_at": "2026-12-21T10:00:00Z"])]))
        transport.on(update, .json(200, ["policy": policy()]))
        let editor = try editor(transport, cap())
        editor.tokens = "2000"
        await editor.save()
        XCTAssertEqual(editor.problem, .stale)
        XCTAssertEqual(editor.tokens, "5")
        XCTAssertEqual(editor.cap?.maxTokens, 5, "the delete question names the cap as it is now")
        XCTAssertTrue(transport.requests(update).isEmpty)
    }

    func testRemovalReadsFirstAndSaysWhyItFailed() async throws {
        let transport = QueuedTransport()
        transport.on(list, .fail(.notConnectedToInternet), caps([policy()]))
        transport.on(remove, .json(409, refusal("conflict")))
        let unread = try editor(transport, cap())
        await unread.delete()
        XCTAssertEqual(unread.problem, .stale)
        XCTAssertTrue(transport.requests(remove).isEmpty)
        await unread.delete()
        XCTAssertEqual(unread.problem, .followsAgentBudget)

        transport.on(list, caps([]))
        let gone = try editor(transport, cap())
        await gone.delete()
        XCTAssertEqual(gone.problem, .gone)
        XCTAssertEqual(transport.requests(remove).count, 1)

        transport.on(list, caps([policy()]))
        transport.on(remove, .json(200, ["status": "deleted"]))
        let removed = try editor(transport, cap())
        await removed.delete()
        XCTAssertTrue(removed.isDone)
    }

    func testOnlyAManagerWithTheServersSayChangesCaps() async throws {
        let json = #"{"contract_version":"2026-12-29","features":{"usage":{"state":"on","children":{"caps_write":{"state":"on"}}}}}"#
        let capabilities = try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(json.utf8))
        let transport = QueuedTransport()
        XCTAssertEqual(UsageStore(try workspace(transport, capabilities: capabilities)).capWriteState, .on)
        XCTAssertEqual(UsageStore(try workspace(transport, role: .member, capabilities: capabilities)).capWriteState, .unsupported)
        XCTAssertEqual(UsageStore(try workspace(transport)).capWriteState, .unsupported)
        XCTAssertTrue(try cap(["source": "agent_budget_monthly_cents"]).followsAgentBudget)
    }
}
