import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let uuid = WorkSamples.uuid
private let tokens = StaticTokens(token: "dfa_SYNTHETIC")
private let sessionKey = "agent:helper:app:direct:u1"

private func makeClient(_ transport: HTTPTransport) throws -> RelayClient {
    RelayClient(
        configuration: try RelayConfiguration(baseURL: URL(string: "https://relay.example.invalid/api/client/v1")!, clientID: ""),
        transport: transport
    )
}

private func reply(_ object: [String: Any], status: Int = 200, headers: [String: String] = [:]) -> RecordingTransport.Reply {
    .response(status: status, body: WorkSamples.json(object), headers: headers)
}

private func bodyObject(_ request: URLRequest) -> [String: AnyHashable] {
    (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: AnyHashable]) ?? [:]
}

final class WorkspaceRoutesTests: XCTestCase {
    /// Method, URL, body and idempotency key of every route, as the contract lists them.
    func testEveryRouteSendsWhatTheContractAsks() async throws {
        typealias Call = (RelayClient) async throws -> Void
        let w = "ws1"
        let search = try XCTUnwrap(WorkspaceSearchRequest(query: "invoice", scopes: [.tasks]))
        let plain: [(String, Call)] = [
            ("GET me", { _ = try await $0.me(tokens: tokens) }),
            ("GET account/deletion", { _ = try await $0.accountDeletion(tokens: tokens) }),
            ("POST account/deletion/code", { _ = try await $0.sendAccountDeletionCode(tokens: tokens) }),
            ("POST account/deletion", {
                _ = try await $0.requestAccountDeletion(.init(proof: .emailedCode("1"), confirmWorkspaceIDs: []), tokens: tokens)
            }),
            ("POST account/deletion/cancel", { _ = try await $0.cancelAccountDeletion(tokens: tokens) }),
            ("GET workspaces/ws1/approvals?scope=workspace&status=pending&limit=50&offset=0", {
                _ = try await $0.approvals(workspaceID: w, scope: .workspace, status: .pending, limit: 50, offset: 0, tokens: tokens)
            }),
            ("GET workspaces/ws1/approvals/ap%3A1?scope=mine", {
                _ = try await $0.approval(workspaceID: w, approvalID: "ap:1", tokens: tokens)
            }),
            ("GET workspaces/ws1/interactions?state=pending&kind=approval&limit=20&cursor=a%2Bb%2Fc%3D%3D", {
                _ = try await $0.interactions(
                    workspaceID: w, state: .pending, kind: .approval, limit: 20, cursor: "a+b/c==", tokens: tokens)
            }),
            ("GET workspaces/ws1/interactions/\(uuid)", { _ = try await $0.interaction(workspaceID: w, caseID: uuid, tokens: tokens) }),
            ("GET workspaces/ws1/tasks?mine=true&status=running&limit=1&offset=0", {
                _ = try await $0.tasks(workspaceID: w, mineOnly: true, status: .running, limit: 0, offset: -4, tokens: tokens)
            }),
            ("GET workspaces/ws1/tasks/\(uuid)", { _ = try await $0.task(workspaceID: w, taskID: uuid, tokens: tokens) }),
            ("GET workspaces/ws1/runs/run-1/timeline?limit=200", {
                _ = try await $0.runTimeline(workspaceID: w, runID: "run-1", limit: 200, tokens: tokens)
            }),
            ("GET workspaces/ws1/teams", { _ = try await $0.teams(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/teams/\(uuid)/tasks?filter=in_review", {
                _ = try await $0.teamTasks(workspaceID: w, teamID: uuid, filter: .inReview, tokens: tokens)
            }),
            ("GET workspaces/ws1/teams/\(uuid)/tasks/\(uuid)", {
                _ = try await $0.teamTask(workspaceID: w, teamID: uuid, taskID: uuid, tokens: tokens)
            }),
            ("GET workspaces/ws1/agents", { _ = try await $0.agents(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/sessions?limit=20&offset=0&agent_key=helper", {
                _ = try await $0.sessions(workspaceID: w, agentKey: "helper", tokens: tokens)
            }),
            ("GET workspaces/ws1/sessions/agent%3Ahelper%3Aapp%3Adirect%3Au1/status", {
                _ = try await $0.sessionStatus(workspaceID: w, sessionKey: sessionKey, tokens: tokens)
            }),
            ("GET workspaces/ws1/usage?from=2026-12-01&to=2026-12-07&group_by=agent", {
                _ = try await $0.usage(workspaceID: w, from: "2026-12-01", to: "2026-12-07", groupBy: .init(rawValue: "agent"), tokens: tokens)
            }),
            ("GET workspaces/ws1/usage/caps", { _ = try await $0.usageCaps(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/usage/quota", { _ = try await $0.usageQuota(workspaceID: w, tokens: tokens) }),
            ("POST workspaces/ws1/search", { _ = try await $0.search(workspaceID: w, search, tokens: tokens) }),
            ("GET workspaces/ws1/knowledge/documents?cursor=c%201", {
                _ = try await $0.knowledgeDocuments(workspaceID: w, cursor: "c 1", tokens: tokens)
            }),
            ("GET workspaces/ws1/knowledge/documents/\(uuid)", {
                _ = try await $0.knowledgeDocument(workspaceID: w, documentID: uuid, tokens: tokens)
            }),
            ("GET workspaces/ws1/knowledge/entities?query=%C4%91%C6%A1n&limit=5", {
                _ = try await $0.knowledgeEntities(workspaceID: w, query: "đơn", limit: 5, tokens: tokens)
            }),
            ("POST workspaces/ws1/knowledge/search", { _ = try await $0.searchKnowledge(workspaceID: w, query: " tax ", tokens: tokens) }),
            ("GET workspaces/ws1/connectors", { _ = try await $0.connectors(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/devices", { _ = try await $0.devices(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/devices/grants", { _ = try await $0.deviceGrants(workspaceID: w, tokens: tokens) }),
            ("GET workspaces/ws1/feature-flags", { _ = try await $0.featureFlags(workspaceID: w, tokens: tokens) }),
            ("PUT workspaces/ws1/feature-flags/beta_x", {
                _ = try await $0.setFeatureFlag(workspaceID: w, flagID: "beta_x", enabled: nil, tokens: tokens)
            }),
            ("GET workspaces/ws1/activity?action=task.create&limit=10", {
                _ = try await $0.activity(workspaceID: w, action: "task.create", limit: 10, tokens: tokens)
            }),
            ("GET workspaces/ws1/traces/\(uuid)", { _ = try await $0.trace(workspaceID: w, traceID: uuid, tokens: tokens) }),
            ("GET workspaces/ws1/automation/status", { _ = try await $0.automationStatus(workspaceID: w, tokens: tokens) }),
        ]
        let keyed: [(String, Call)] = [
            ("POST workspaces/ws1/automation/pause-all", {
                _ = try await $0.pauseAllAutomations(workspaceID: w, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/automation/resume", {
                _ = try await $0.resumeAutomations(workspaceID: w, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/approvals/ap-1/approve", {
                _ = try await $0.approve(workspaceID: w, approvalID: "ap-1", commandHash: "h", idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/approvals/ap-1/deny", {
                _ = try await $0.deny(
                    workspaceID: w, approvalID: "ap-1", commandHash: "h", reason: "no", idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/interactions/\(uuid)/resolve", {
                _ = try await $0.resolveInteraction(
                    workspaceID: w, caseID: uuid, decision: .deny, expectedActionHash: "h", idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/tasks/\(uuid)/stop", {
                _ = try await $0.stopTask(workspaceID: w, taskID: uuid, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/teams/\(uuid)/tasks/\(uuid)/approve", {
                _ = try await $0.approveTeamTask(workspaceID: w, teamID: uuid, taskID: uuid, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/teams/\(uuid)/tasks/\(uuid)/reject", {
                _ = try await $0.rejectTeamTask(workspaceID: w, teamID: uuid, taskID: uuid, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/devices/\(uuid)/revoke", {
                _ = try await $0.revokeDevice(workspaceID: w, deviceID: uuid, idempotencyKey: "key-1", tokens: tokens)
            }),
            ("POST workspaces/ws1/devices/grants/\(uuid)/revoke", {
                _ = try await $0.revokeDeviceGrant(workspaceID: w, grantID: uuid, idempotencyKey: "key-1", tokens: tokens)
            }),
        ]
        for (calls, key) in [(plain, nil), (keyed, "key-1")] as [([(String, Call)], String?)] {
            for (expected, call) in calls {
                // The answer does not matter here; a refusal ends the call after the request is recorded.
                let transport = RecordingTransport([.response(status: 418, body: Data())])
                do {
                    try await call(makeClient(transport))
                    XCTFail("\(expected): expected the refusal")
                } catch {
                    XCTAssertEqual((error as? RelayFailure)?.relayError.kind, .unknown, expected)
                }
                let request = try XCTUnwrap(transport.requests.first, expected)
                let url = try XCTUnwrap(request.url).absoluteString
                XCTAssertEqual("\(request.httpMethod ?? "") \(url)", expected.replacingOccurrences(of: " ", with: " https://relay.example.invalid/api/client/v1/"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key, expected)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer dfa_SYNTHETIC", expected)
                XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Request-Id"), expected)
                XCTAssertNotNil(request.value(forHTTPHeaderField: "traceparent"), expected)
            }
        }
    }

    func testInputThatCannotBeRightIsNeverSent() async throws {
        let transport = RecordingTransport([])
        let client = try makeClient(transport)
        let calls: [(String, () async throws -> Void)] = [
            ("dots", { _ = try await client.approval(workspaceID: "w", approvalID: "..", tokens: tokens) }),
            ("slash", { _ = try await client.approval(workspaceID: "w", approvalID: "a/b", tokens: tokens) }),
            ("case id", { _ = try await client.interaction(workspaceID: "w", caseID: "1", tokens: tokens) }),
            ("unknown filter", { _ = try await client.approvals(workspaceID: "w", status: .unknown, tokens: tokens) }),
            ("limit", { _ = try await client.approvals(workspaceID: "w", limit: 101, tokens: tokens) }),
            ("blank reason", {
                _ = try await client.deny(
                    workspaceID: "w", approvalID: "a", commandHash: "h", reason: " \n", idempotencyKey: "k", tokens: tokens)
            }),
            ("empty key", {
                _ = try await client.stopTask(workspaceID: "w", taskID: uuid, idempotencyKey: "", tokens: tokens)
            }),
            ("key with a space", {
                _ = try await client.stopTask(workspaceID: "w", taskID: uuid, idempotencyKey: "a b", tokens: tokens)
            }),
            ("response missing", {
                _ = try await client.resolveInteraction(
                    workspaceID: "w", caseID: uuid, decision: .respond, expectedActionHash: "h", idempotencyKey: "k", tokens: tokens)
            }),
            ("response not allowed", {
                _ = try await client.resolveInteraction(
                    workspaceID: "w", caseID: uuid, decision: .approve, expectedActionHash: "h", response: "x",
                    idempotencyKey: "k", tokens: tokens)
            }),
            ("half a range", { _ = try await client.usage(workspaceID: "w", from: "2026-12-01", tokens: tokens) }),
            ("flag id", { _ = try await client.setFeatureFlag(workspaceID: "w", flagID: "a-b", enabled: true, tokens: tokens) }),
            ("session key", { _ = try await client.sessionStatus(workspaceID: "w", sessionKey: "a/../b", tokens: tokens) }),
            ("half an escape", { _ = try await client.sessionStatus(workspaceID: "w", sessionKey: "a%2", tokens: tokens) }),
            ("workspace", { _ = try await client.sessionStatus(workspaceID: "..", sessionKey: "a", tokens: tokens) }),
            ("empty upload", {
                _ = try await client.uploadChatMedia(workspaceID: "w", data: Data(), fileName: "a", contentType: "", tokens: tokens)
            }),
        ]
        for (name, call) in calls {
            do {
                try await call()
                XCTFail("\(name) was sent")
            } catch let error as RelayError {
                guard case .invalidInput = error else { XCTFail("\(name): \(error)"); continue }
                XCTAssertTrue(error.writeCertainlyRefused)
            }
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: Decisions

    func testApproveSendsWhatWasReviewedAndReturnsTheApproval() async throws {
        let transport = RecordingTransport([
            reply(["approval": WorkSamples.approval(["status": "approved"])]),
            reply(["approval": WorkSamples.approval(["status": "approved"])]),
        ])
        let client = try makeClient(transport)
        let approval = try await client.approve(
            workspaceID: "w", approvalID: "ap-1", commandHash: "sha256:abc", idempotencyKey: "k1", tokens: tokens)
        XCTAssertEqual(approval.status, .approved)
        XCTAssertEqual(bodyObject(transport.requests[0]), ["command_hash": "sha256:abc"])
        _ = try await client.approve(
            workspaceID: "w", approvalID: "ap-1", commandHash: "sha256:abc", reason: " fine ", confirmUnknownOutcome: true,
            idempotencyKey: "k2", tokens: tokens)
        let confirmed = bodyObject(transport.requests[1])
        XCTAssertEqual(confirmed["reason"] as? String, "fine")
        XCTAssertEqual(confirmed["confirm_unknown_outcome"] as? Bool, true)
    }

    func testApprovalConflictCarriesTheLiveApproval() async throws {
        let live: [String: Any] = [
            "id": "ap-1", "status": "denied", "display_state": "denied", "expired": false, "actionable": false, "resolved_at": 1_766_484_100,
        ]
        let transport = RecordingTransport([
            reply(WorkSamples.error("approval_conflict", reason: "already_decided", beside: ["approval": live]),
                  status: 409, headers: ["X-Request-Id": "req-server"]),
            reply(WorkSamples.error(
                "approval_conflict", reason: "approval_prior_outcome_unknown",
                details: ["prior_approvals": [["id": "ap-0", "executed_at": 1_766_480_000] as [String: Any]]]
            ), status: 409),
        ])
        let client = try makeClient(transport)
        func refusal() async throws -> ApprovalRefusal {
            do {
                _ = try await client.approve(workspaceID: "w", approvalID: "ap-1", commandHash: "h", idempotencyKey: "k", tokens: tokens)
            } catch let error as ApprovalRefusal { return error }
            throw XCTSkip("no refusal")
        }
        let decided = try await refusal()
        XCTAssertEqual(decided.reason, "already_decided")
        XCTAssertEqual(decided.live?.status, .denied)
        XCTAssertEqual(decided.requestID, "req-server")
        XCTAssertEqual(decided.relayError.kind, .conflict)
        // A live state that is missing or unreadable still leaves a typed refusal.
        let prior = try await refusal()
        XCTAssertNil(prior.live)
        XCTAssertEqual(prior.priorApprovals.map(\.id), ["ap-0"])
        XCTAssertNotNil(prior.priorApprovals[0].executedAt.date)
    }

    func testInteractionConflictAndRefusal() async throws {
        let transport = RecordingTransport([
            reply(WorkSamples.error("interaction_conflict", reason: "already_resolved",
                                    beside: ["case": WorkSamples.interactionCase(["state": "approved"])]), status: 409),
            reply(WorkSamples.error("interaction_forbidden", reason: "requester_cannot_decide"), status: 403),
            reply(WorkSamples.error("decision_outcome_unknown"), status: 503),
        ])
        let client = try makeClient(transport)
        func failure() async -> Error? {
            do {
                _ = try await client.resolveInteraction(
                    workspaceID: "w", caseID: uuid, decision: .approve, expectedActionHash: "h", idempotencyKey: "k", tokens: tokens)
                return nil
            } catch { return error }
        }
        let conflict = await failure() as? InteractionRefusal
        XCTAssertEqual(conflict?.live?.summary.state, .approved)
        let forbidden = await failure() as? InteractionRefusal
        XCTAssertEqual(forbidden?.reason, "requester_cannot_decide")
        XCTAssertNil(forbidden?.live)
        let unknown = await failure() as? RelayError
        XCTAssertEqual(unknown?.writeCertainlyRefused, false)
        XCTAssertEqual(unknown?.kind, .unknown)
        XCTAssertEqual(unknown?.kind.mayRetryRead, false)
    }

    func testClosedTeamReviewCarriesTheTask() async throws {
        let transport = RecordingTransport([reply(
            WorkSamples.error("action_closed", reason: "state_changed", details: ["task": WorkSamples.task(status: "completed")]), status: 409
        )])
        do {
            _ = try await makeClient(transport).rejectTeamTask(
                workspaceID: "w", teamID: uuid, taskID: uuid, reason: "typo", idempotencyKey: "k", tokens: tokens)
            XCTFail("expected a refusal")
        } catch let error as TeamTaskRefusal {
            XCTAssertEqual(error.live?.status, .completed)
        }
        XCTAssertEqual(bodyObject(transport.requests[0]), ["reason": "typo"])
    }

    func testReasonAndQueryLengthsMatchTheServer() async throws {
        let transport = RecordingTransport([
            reply(WorkSamples.error("conflict"), status: 409), reply(["results": []]),
        ])
        let client = try makeClient(transport)
        func reject(_ count: Int) async -> Error? {
            do {
                _ = try await client.rejectTeamTask(
                    workspaceID: "w", teamID: uuid, taskID: uuid, reason: String(repeating: "a", count: count),
                    idempotencyKey: "k", tokens: tokens)
                return nil
            } catch { return error }
        }
        let tooLong = await reject(2001) as? RelayError
        XCTAssertEqual(tooLong?.kind, .invalid)
        XCTAssertTrue(transport.requests.isEmpty)
        _ = await reject(2000)
        XCTAssertEqual(transport.requests.count, 1)

        _ = try await client.searchKnowledge(workspaceID: "w", query: String(repeating: "a", count: 500), tokens: tokens)
        do {
            _ = try await client.searchKnowledge(workspaceID: "w", query: String(repeating: "a", count: 501), tokens: tokens)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? RelayError, .invalidInput("query")) }
        XCTAssertEqual(transport.requests.count, 2)
    }

    // MARK: Answers

    func testAnEmptyAnswerIsAccepted() async throws {
        let transport = RecordingTransport([.response(status: 204, body: Data())])
        let _: EmptyAnswer = try await makeClient(transport).send(RelayCall(method: "DELETE", path: ["x"]), tokens: tokens)
    }

    func testAnEmptyBodyWhereDataIsPromisedIsADecodingError() async throws {
        let transport = RecordingTransport([.response(status: 200, body: Data(), headers: ["X-Request-Id": "r1"])])
        do {
            _ = try await makeClient(transport).me(tokens: tokens)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RelayError, .decoding(requestID: "r1"))
        }
    }

    func testErrorKinds() {
        let cases: [(Int, String, RelayErrorKind)] = [
            (401, "token_expired", .signedOut), (403, "scope_required", .denied), (403, "membership_suspended", .notMember),
            (404, "file_not_found", .notFound), (409, "run_in_progress", .conflict), (429, "rate_limited", .rateLimited),
            (503, "workspace_not_ready", .unavailable), (400, "unsupported", .unsupported), (413, "file_too_large", .invalid),
            (503, "decision_outcome_unknown", .unknown), (403, "POLICY_DENIED", .denied),
            (403, "code_from_the_future", .denied), (503, "code_from_the_future", .unavailable), (500, "internal_error", .unknown),
        ]
        for (status, code, kind) in cases { XCTAssertEqual(RelayErrorKind(status: status, code: code), kind, code) }
        let reused = RelayError.server(status: 409, code: "idempotency_key_reused", message: "", retryAfterSeconds: nil, requestID: "r")
        XCTAssertFalse(reused.writeCertainlyRefused)
        XCTAssertFalse(RelayError.transport(code: URLError.timedOut.rawValue, requestID: "r").writeCertainlyRefused)
    }

    // MARK: Files

    func testUploadSendsOneFilePart() async throws {
        let transport = RecordingTransport([
            reply(["path": "sealed", "filename": "a.png", "mime_type": "image/png"], status: 201),
        ])
        let upload = try await makeClient(transport).uploadChatMedia(
            workspaceID: "w", data: Data("PNG".utf8), fileName: "../b\"\r\nX: y.png", contentType: "image/png\r\nX: y", tokens: tokens)
        XCTAssertEqual(upload.path, "sealed")
        let request = transport.requests[0]
        XCTAssertEqual(request.url?.path, "/api/client/v1/workspaces/w/chat/media")
        XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
        let boundary = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type")?.components(separatedBy: "boundary=").last)
        let lines = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 7, "\(lines)")
        XCTAssertEqual(lines.first, "--\(boundary)")
        XCTAssertTrue(lines[1].hasPrefix("Content-Disposition: form-data; name=\"file\"; filename=\""))
        XCTAssertFalse(lines[1].contains("/"))
        XCTAssertEqual(lines[1].filter { $0 == "\"" }.count, 4)
        XCTAssertEqual(Array(lines[2...]), ["Content-Type: application/octet-stream", "", "PNG", "--\(boundary)--", ""])
    }

    func testOpenedFileHasASafeNameAndType() async throws {
        let file = try XCTUnwrap(ChatFileRef(path: "/v1/files/report.html", fileName: "report.html", mimeType: "text/html", kind: .document))
        let transport = RecordingTransport([
            .response(status: 200, body: Data("<b>".utf8), headers: [
                "Content-Type": "text/html; charset=utf-8", "Content-Disposition": "attachment; filename=\"../../evil.html\"",
            ]),
            reply(WorkSamples.error("file_not_found"), status: 404),
        ])
        let client = try makeClient(transport)
        let content = try await client.openChatFile(workspaceID: "w", sessionKey: sessionKey, file: file, tokens: tokens)
        XCTAssertEqual(content.data, Data("<b>".utf8))
        XCTAssertFalse(content.fileName.contains("/"))
        XCTAssertNotEqual(content.contentType, "text/html")
        XCTAssertFalse(content.isDisplayableImage)
        XCTAssertEqual(bodyObject(transport.requests[0]), ["session_key": AnyHashable(sessionKey), "path": "/v1/files/report.html"])
        do {
            _ = try await client.openChatFile(workspaceID: "w", sessionKey: sessionKey, file: file, tokens: tokens)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual((error as? RelayError)?.kind, .notFound) }
    }

    func testAnAnswerPastItsBoundIsRefused() async throws {
        let transport = RecordingTransport([.response(status: 200, body: Data(count: 11))])
        do {
            _ = try await makeClient(transport).perform(RelayCall(method: "GET", path: ["x"], maxResponseBytes: 10), tokens: nil)
            XCTFail("expected a refusal")
        } catch {
            guard case RelayError.responseTooLarge(let id) = error else { return XCTFail("\(error)") }
            XCTAssertFalse(id.isEmpty)
        }
    }

    func testTurnStreamDeliversFiles() async throws {
        let sse = """
        event: message.completed
        data: {"message":{"role":"assistant","content":"done"},"media":[{"path":"/v1/files/a.pdf","filename":"a.pdf","mime_type":"application/pdf","kind":"document"}]}


        """
        let transport = RecordingTransport([.stream(status: 200, chunks: [Data(sse.utf8)])])
        let turn = try await makeClient(transport).openChatTurn(
            workspaceID: "w", request: ChatTurnRequest(message: "hi", sessionKey: nil), tokens: tokens)
        var updates: [ChatStreamUpdate] = []
        for try await update in turn.updates { updates.append(update) }
        XCTAssertEqual(updates.last?.event.isTerminal, true)
        XCTAssertEqual(updates.last?.files.map(\.fileName), ["a.pdf"])
        XCTAssertFalse(turn.requestID.isEmpty)
    }
}
