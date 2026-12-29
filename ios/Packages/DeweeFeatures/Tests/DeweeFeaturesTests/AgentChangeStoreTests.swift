import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

@MainActor
final class AgentChangeStoreTests: XCTestCase {
    private let caseID = "00000000-0000-4000-8000-000000000002"
    private let change = AgentChange.create(AgentDraft(name: "Trợ lý kho"))

    private var pending: [String: Any] {
        ["approval": [
            "status": "pending", "approval_id": "apr-1",
            "interaction_path": "/api/client/v1/workspaces/ws1/interactions/\(caseID)",
        ]]
    }

    private func interaction(_ state: String) throws -> [String: Any] {
        var body = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: ConformanceFixtures.data("fixtures/http/interaction-resolve-ok.json")) as? [String: Any])
        var detail = try XCTUnwrap(body["case"] as? [String: Any])
        detail["state"] = state
        body["case"] = detail
        return body
    }

    private func store(_ transport: QueuedTransport, role: WorkspaceRole = .owner) throws -> AgentChangeStore {
        let capabilities = WorkspaceCapabilities(contractVersion: "1", features: ["agents": .init(state: .on)])
        return AgentChangeStore(try workspace(transport, role: role, capabilities: capabilities))
    }

    private func keys(_ transport: QueuedTransport) -> [String?] {
        transport.requests("POST ws1/agents").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
    }

    func testAnApprovedChangeIsSentAgainWithTheSameKeyAndTheApproval() async throws {
        let transport = QueuedTransport()
        transport.on("POST ws1/agents", .json(202, pending), .json(200, ["ok": true, "agentId": "a"]))
        transport.on("GET interactions/\(caseID)", .json(200, try interaction("pending")), .json(200, try interaction("approved")))
        let store = try store(transport)
        await store.submit(change)
        guard case .waiting = store.entry(.newAgent)?.stage else { return XCTFail("not waiting") }
        XCTAssertEqual(store.doneCount, 0)

        // A second submit while one waits sends nothing.
        await store.submit(.create(AgentDraft(name: "Other")))
        await store.refresh()
        XCTAssertEqual(transport.requests("POST ws1/agents").count, 1)
        await store.refresh()

        XCTAssertEqual(store.entry(.newAgent)?.stage, .done)
        XCTAssertEqual(store.doneCount, 1)
        let sent = transport.requests("POST ws1/agents")
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(keys(transport)[0], keys(transport)[1])
        XCTAssertNil(sent[0].jsonBody["approval_id"])
        XCTAssertEqual(sent[1].jsonBody["approval_id"] as? String, "apr-1")
        XCTAssertEqual(sent[1].jsonBody["name"] as? String, "Trợ lý kho")
    }

    func testADeniedApprovalEndsTheChange() async throws {
        let transport = QueuedTransport()
        transport.on("POST ws1/agents", .json(202, pending))
        transport.on("GET interactions/\(caseID)", .json(200, try interaction("denied")))
        let store = try store(transport)
        await store.submit(change)
        await store.check(.newAgent)
        XCTAssertEqual(store.entry(.newAgent)?.stage, .declined(.denied))
        XCTAssertEqual(transport.requests("POST ws1/agents").count, 1)
    }

    func testAnUnclearSendIsRetriedWithItsKeyAndANewChangeGetsANewOne() async throws {
        let transport = QueuedTransport()
        transport.on(
            "POST ws1/agents", .fail(.timedOut), .json(409, refusal("response_conflict")),
            .json(400, refusal("invalid_request")), .json(200, ["ok": true]))
        let store = try store(transport)
        await store.submit(change)
        guard case .unclear = store.entry(.newAgent)?.stage else { return XCTFail("not unclear") }
        // A conflict on the repeat may be the first attempt still running.
        await store.retry(.newAgent)
        guard case .unclear = store.entry(.newAgent)?.stage else { return XCTFail("not unclear") }
        await store.retry(.newAgent)
        guard case .refused = store.entry(.newAgent)?.stage else { return XCTFail("not refused") }
        await store.submit(change)
        XCTAssertEqual(store.entry(.newAgent)?.stage, .done)
        let sent = keys(transport)
        XCTAssertEqual(Set(sent.prefix(3)).count, 1)
        XCTAssertNotEqual(sent[3], sent[0])
    }

    func testAMemberIsNotOfferedAndSendsNothing() async throws {
        let transport = QueuedTransport()
        let store = try store(transport, role: .member)
        XCTAssertFalse(store.mayChange)
        await store.submit(change)
        XCTAssertNil(store.entry(.newAgent))
        XCTAssertEqual(transport.requests("POST ws1/agents").count, 0)
    }

    func testOversightSendsTheHashAndKeepsTheNewOne() async throws {
        let transport = QueuedTransport()
        transport.on("POST agents/kho/oversight", .json(200, ["set": true, "hash": "h2"]))
        let store = try store(transport)
        await store.submit(.oversight(
            agent: "kho", .set(reviewers: .owners, askAboutEverything: true, locale: "vi"), expectedHash: ""))
        XCTAssertEqual(store.oversightHashes["kho"], "h2")
        let body = transport.requests("POST agents/kho/oversight")[0].jsonBody
        XCTAssertEqual(body["expected_hash"] as? String, "")
        let config = body["config"] as? [String: Any]
        XCTAssertEqual((config?["backup"] as? [String: Any])?["role"] as? String, "owner")
        XCTAssertEqual(config?["locale"] as? String, "vi")
        XCTAssertNil(config?["managers"])
    }

    func testAPreviewChangesNothing() async throws {
        let transport = QueuedTransport()
        let policy: [String: Any] = ["profile": "coding", "deny": ["group:web", "exec"]]
        transport.on("POST agents/kho/tools", .json(200, [
            "validateOnly": true, "version": "v1", "changed": false, "current": policy, "result": policy,
        ]))
        let store = try store(transport)
        let preview = try await store.preview(agent: "kho", ToolPolicyEdit())
        XCTAssertEqual(transport.requests("POST agents/kho/tools")[0].jsonBody["validate_only"] as? Bool, true)
        let current = try XCTUnwrap(preview?.current)
        // What has no switch here stays blocked.
        XCTAssertEqual(current.edit(profile: .coding, blocked: [.web]), ToolPolicyEdit())
        XCTAssertEqual(
            current.edit(profile: .minimal, blocked: [.fs]),
            ToolPolicyEdit(profile: "minimal", denyAdd: ["group:fs"], denyRemove: ["group:web"]))
    }

    func testClosingDropsEverything() async throws {
        let transport = QueuedTransport()
        transport.on("POST ws1/agents", .json(202, pending))
        let store = try store(transport)
        await store.submit(change)
        store.close()
        XCTAssertNil(store.entry(.newAgent))
    }
}
