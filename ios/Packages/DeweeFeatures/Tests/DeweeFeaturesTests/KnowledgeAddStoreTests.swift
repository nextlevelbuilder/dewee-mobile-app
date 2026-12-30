import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class KnowledgeAddStoreTests: XCTestCase {
    private let create = "POST knowledge/documents"
    private let agentList = "GET ws1/agents"

    private func capabilities(_ create: String = "on", knowledge: String = "on") throws -> WorkspaceCapabilities {
        let json = #"{"contract_version":"2026-12-29","features":{"knowledge":{"state":"\#(knowledge)","children":{"document_create":{"state":"\#(create)"}}}}}"#
        return try JSONDecoder().decode(WorkspaceCapabilities.self, from: Data(json.utf8))
    }

    private var added: QueuedTransport.Answer {
        .json(200, ["document": [
            "id": "d1", "title": "Prices", "path": "p", "doc_type": "note", "scope": "personal",
            "created_at": "", "updated_at": "",
        ]])
    }

    private func store(_ transport: QueuedTransport, role: WorkspaceRole = .member) async throws -> KnowledgeAddStore {
        transport.on(agentList, .json(200, ["super_agent_key": "super-agent", "agents": [
            ["key": "helper", "id": "a-help", "name": "Helper", "status": "active", "model": "", "provider": "", "is_super": false],
            ["key": "super-agent", "id": "a-super", "name": "Super", "status": "active", "model": "", "provider": "", "is_super": true],
        ]]))
        let store = KnowledgeAddStore(try workspace(transport, role: role, capabilities: capabilities()))
        await store.agents.refresh()
        store.title = "  Prices "
        store.content = "Chair: 10"
        return store
    }

    func testTheMainAgentIsPickedAndOnlyAnOwnerShares() async throws {
        let member = try await store(QueuedTransport())
        XCTAssertEqual(member.agentID, "a-super")
        member.scope = .shared
        XCTAssertEqual(member.draft.scope, .personal)
        let owner = try await store(QueuedTransport(), role: .owner)
        owner.scope = .shared
        owner.pickedAgentID = "a-help"
        XCTAssertEqual(owner.draft, KnowledgeDocumentDraft(agentID: "a-help", title: "Prices", content: "Chair: 10", scope: .shared))
    }

    func testTheFourFieldsGoWithAKeyAndTheFormEmpties() async throws {
        let transport = QueuedTransport()
        transport.on(create, added)
        let store = try await store(transport)
        await store.add()
        XCTAssertEqual(store.phase, .added(title: "Prices"))
        XCTAssertEqual(store.addedCount, 1)
        XCTAssertEqual(store.title + store.content, "")
        let request = try XCTUnwrap(transport.requests(create).first)
        XCTAssertEqual(Set(request.jsonBody.keys), ["agent_id", "title", "content", "scope"])
        XCTAssertEqual(request.jsonBody["title"] as? String, "Prices")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
    }

    func testAnUnclearAnswerIsRepeatedWithItsKeyAndOtherTextGetsAnother() async throws {
        let transport = QueuedTransport()
        transport.on(create, .fail(.timedOut), .json(409, refusal("response_conflict")), .fail(.timedOut), added)
        let store = try await store(transport)
        await store.add()
        guard case .unclear = store.phase else { return XCTFail("\(store.phase)") }
        await store.add()
        guard case .unclear = store.phase else { return XCTFail("\(store.phase)") }
        store.content = "Chair: 12"
        await store.add()
        await store.add()
        XCTAssertEqual(store.phase, .added(title: "Prices"))
        let keys = transport.requests(create).compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys.count, 4)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertNotEqual(keys[1], keys[2])
        XCTAssertEqual(keys[2], keys[3])
    }

    func testARefusalSaysWhyAndKeepsTheText() async throws {
        let cases: [(Int, String, KnowledgeAddStore.Refusal)] = [
            (403, "scope_required", .signInAgain), (403, "forbidden", .denied), (404, "not_found", .agentGone),
            (404, "client_unavailable", .unavailable), (400, "invalid_request", .invalid), (429, "rate_limited", .rateLimited),
        ]
        for (status, code, expected) in cases {
            let transport = QueuedTransport()
            transport.on(create, .json(status, refusal(code)))
            let store = try await store(transport)
            await store.add()
            guard case .refused(let why, _) = store.phase else { return XCTFail("\(code): \(store.phase)") }
            XCTAssertEqual(why, expected, code)
            XCTAssertEqual(store.content, "Chair: 10")
        }
    }

    func testNothingIsSentWithoutTheCapabilityOrOutOfBounds() async throws {
        let transport = QueuedTransport()
        let store = try await store(transport)
        store.title = String(repeating: "a", count: 201)
        XCTAssertFalse(store.canAdd)
        store.title = "ok"
        store.content = " \n "
        XCTAssertFalse(store.canAdd)
        store.content = "text\u{0}"
        XCTAssertFalse(store.canAdd)
        store.content = "text"
        XCTAssertTrue(store.canAdd)
        XCTAssertTrue(store.adopt(try workspace(transport, capabilities: capabilities("forbidden"))))
        XCTAssertFalse(store.canAdd)
        XCTAssertEqual(store.content, "text")
        await store.add()
        XCTAssertTrue(transport.requests(create).isEmpty)
    }

    func testAMemberWhoMayNotBrowseStillFindsKnowledge() async throws {
        let transport = QueuedTransport()
        func state(_ create: String, _ knowledge: String) throws -> CapabilityState {
            MoreEntry.knowledge.state(in: try workspace(transport, capabilities: capabilities(create, knowledge: knowledge)))
        }
        XCTAssertEqual(try state("on", "forbidden"), .on)
        XCTAssertEqual(try state("forbidden", "forbidden"), .forbidden)
        XCTAssertEqual(try state("on", "off"), .off)
        // A sign-in made before adding was offered still reaches the screen that says to sign in again.
        XCTAssertEqual(try state("scope_required", "forbidden"), .on)
        XCTAssertEqual(try state("scope_required", "off"), .off)
    }
}
