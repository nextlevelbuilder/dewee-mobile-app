import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class UsageStoreTests: XCTestCase {
    private let report = "GET ws1/usage"
    private let caps = "GET usage/caps"
    private let now = Date(timeIntervalSince1970: 1_798_021_230.75) // 2026-12-23T10:20:30.75Z

    private func usage(
        total: Double = 3, by: String = "agent", rows: [(String, Double)] = [("a1", 1), ("", 2)], currency: String = "USD"
    ) -> [String: Any] {
        var body: [String: Any] = [
            "from": "", "to": "", "currency": currency, "cost_provenance": ["status": "estimated", "currency": currency],
            "breakdown_group_by": by, "data_through": NSNull(), "series": [Any](), "total_cost": total,
        ]
        for key in ["input_tokens", "output_tokens", "cache_read_tokens", "cache_create_tokens", "thinking_tokens",
                    "requests", "llm_calls", "tool_calls", "errors"] { body["total_\(key)"] = 0 }
        for key in ["avg_duration_ms", "avg_ttft_ms", "ttft_count"] { body[key] = 0 }
        body["breakdown"] = rows.map { row -> [String: Any] in
            var line: [String: Any] = ["key": row.0, "total_cost": row.1]
            for key in ["input_tokens", "output_tokens", "cache_read_tokens", "cache_create_tokens", "request_count",
                        "llm_call_count", "tool_call_count", "error_count", "avg_duration_ms"] { line[key] = 0 }
            return line
        }
        return body
    }

    private func policy(_ more: [String: Any] = [:]) -> [String: Any] {
        [
            "id": "p1", "agent_id": NSNull(), "provider_id": NSNull(), "provider_type": NSNull(), "model_id": NSNull(),
            "run_origin": NSNull(), "window": "month", "max_tokens": NSNull(), "max_cost_micros": 5_000_000, "source": "ui",
            "enabled": true, "priority": 0, "created_at": "", "updated_at": "",
        ].merging(more) { $1 }
    }

    private func transport() -> QueuedTransport {
        let transport = QueuedTransport()
        transport.on(report, .json(200, usage()))
        transport.on(caps, .json(200, ["policies": [policy()], "utilization": [Any]()]))
        transport.on("GET usage/quota", .json(200, [
            "enabled": true, "requests_today": 4, "input_tokens_today": 0, "output_tokens_today": 0, "cost_today": 0.5,
            "unique_users_today": 1, "entries": [Any](),
        ]))
        transport.on("GET ws1/agents", .json(200, ["super_agent_key": "mia", "agents": [
            ["key": "mia", "id": "a1", "name": "Mia", "status": "active", "model": "", "provider": "", "is_super": true],
        ]]))
        return transport
    }

    private func store(_ transport: QueuedTransport, role: WorkspaceRole = .owner, current: Flag = Flag()) throws -> UsageStore {
        let now = now
        return UsageStore(try workspace(transport, role: role, current: current), now: { now })
    }

    func testMonthsAreWholeUTCMonths() {
        let format = ISO8601DateFormatter()
        func text(_ period: UsagePeriod, _ now: String) -> [String] {
            let range = period.range(now: format.date(from: now)!)
            return [format.string(from: range.from), format.string(from: range.to)]
        }
        XCTAssertEqual(text(.thisMonth, "2026-12-23T10:20:30Z"), ["2026-12-01T00:00:00Z", "2026-12-23T10:20:30Z"])
        XCTAssertEqual(text(.lastMonth, "2027-01-05T00:00:00Z"), ["2026-12-01T00:00:00Z", "2027-01-01T00:00:00Z"])
        XCTAssertEqual(text(.thisMonth, "2027-01-01T00:00:00Z"), ["2027-01-01T00:00:00Z", "2027-01-01T00:00:01Z"], "never empty")
    }

    func testTheRangeIsAlwaysSentInWholeSeconds() async throws {
        let transport = transport()
        let store = try store(transport)
        await store.refresh()
        let request = try XCTUnwrap(transport.requests(report).first)
        XCTAssertEqual(request.queryValue("from"), "2026-12-01T00:00:00Z")
        XCTAssertEqual(request.queryValue("to"), "2026-12-23T10:20:30Z")
        XCTAssertEqual(request.queryValue("group_by"), "agent")
        await store.show(.lastMonth)
        XCTAssertEqual(transport.requests(report).last?.queryValue("from"), "2026-11-01T00:00:00Z")
    }

    func testSpendIsNamedByAgentAndSpendOutsideAgentsIsKept() async throws {
        let store = try store(transport())
        await store.refresh()
        let lines = try XCTUnwrap(store.spendByAgent)
        XCTAssertEqual(lines.map(\.id), ["", "a1"])
        XCTAssertEqual(lines.map(\.agentName), [nil, "Mia"])
        XCTAssertEqual(lines.map(\.cost), [2, 1])
    }

    func testABreakdownOfSomethingElseOrAMissingOneIsNotShownAsNoSpend() async throws {
        let transport = transport()
        let store = try store(transport)
        transport.on(report, .json(200, usage(by: "model")))
        await store.refresh()
        XCTAssertNil(store.spendByAgent)
        transport.on(report, .json(200, usage(rows: [])))
        await store.refresh()
        XCTAssertNil(store.spendByAgent)
        transport.on(report, .json(200, usage(total: 0, rows: [])))
        await store.refresh()
        XCTAssertEqual(store.spendByAgent, [])
    }

    func testTheMonthlyCapIsComparedOnlyWithThisMonthInItsCurrency() async throws {
        let transport = transport()
        let store = try store(transport)
        await store.refresh()
        XCTAssertEqual(store.monthlyCapUSD, 5)
        transport.on(report, .json(200, usage(currency: "EUR")))
        await store.refresh()
        XCTAssertNil(store.monthlyCapUSD)
        transport.on(report, .json(200, usage()))
        await store.show(.lastMonth)
        XCTAssertNil(store.monthlyCapUSD)
    }

    func testCapsAreAskedForOnlyWhereTheRoleMaySeeThem() async throws {
        let transport = transport()
        let store = try store(transport, role: .member)
        await store.refresh()
        XCTAssertNil(store.caps)
        XCTAssertTrue(transport.requests(caps).isEmpty)
        XCTAssertNotNil(store.quota.value)
        XCTAssertNil(store.monthlyCapUSD)
    }

    func testAFailedMonthNeverShowsAnotherMonthsNumbers() async throws {
        let transport = transport()
        let store = try store(transport)
        await store.refresh()
        transport.on(report, .fail(.notConnectedToInternet))
        await store.show(.lastMonth)
        XCTAssertNil(store.report.value)
        XCTAssertEqual(store.report.failure?.kind, .offline)
        XCTAssertNotNil(store.quota.value, "one failed part leaves the others")
    }

    func testAnAnswerForAnotherWorkspaceIsDropped() async throws {
        let transport = transport()
        let current = Flag()
        let store = try store(transport, current: current)
        transport.hold(report)
        let work = Task { await store.refresh() }
        try await eventually("the request") { transport.isWaiting }
        current.end()
        store.close()
        transport.release()
        await work.value
        XCTAssertNil(store.report.value)
    }

    func testWhatACapAppliesToIsNamedInFull() throws {
        func read(_ more: [String: Any]) throws -> UsageCapPolicy {
            try JSONDecoder().decode(UsageCapPolicy.self, from: JSONSerialization.data(withJSONObject: policy(more)))
        }
        let names = ["a1": "Mia"]
        XCTAssertEqual(try read([:]).scopes(agentNames: names), [.workspace])
        XCTAssertEqual(try read(["agent_id": "a1", "run_origin": "cron"]).scopes(agentNames: names), [.agent("Mia"), .runs("cron")])
        XCTAssertEqual(try read(["agent_id": "a2"]).scopes(agentNames: names), [.agent(nil)])
        XCTAssertEqual(
            try read(["provider_id": "c", "provider_type": "x\n", "model_id": "m"]).scopes(agentNames: names),
            [.providerConnection, .providerType("x"), .model("m")])
        XCTAssertTrue(try read(["max_cost_micros": 0]).allowsNothing)
        XCTAssertFalse(try read(["max_cost_micros": 0, "enabled": false]).allowsNothing)
        XCTAssertFalse(try read([:]).allowsNothing)
    }
}
