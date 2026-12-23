import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Renews a refused token, after `beforeRenewal` ran while the refresh was on its way.
private struct Tokens: AccessTokenProviding {
    var beforeRenewal: @Sendable () async -> Void = {}
    func accessToken() async throws -> String { "dfa_SYNTHETIC" }
    func refreshAfterUnauthorized(rejected: String) async throws -> String {
        await beforeRenewal()
        return "dfa_RENEWED"
    }
}

/// The scope an app holds for the open workspace; closing it is a sign-out or a workspace switch.
private actor Scope {
    private(set) var isOpen = true
    func close() { isOpen = false }
}

/// Answers every request with one reply, after `beforeReply` ran while the request was on its way.
private final class Relay: HTTPTransport, @unchecked Sendable {
    private let status: Int
    private let body: Data
    private let beforeReply: @Sendable () async -> Void
    private let lock = NSLock()
    private var sent: [URLRequest] = []

    init(status: Int = 200, body: [String: Any], beforeReply: @escaping @Sendable () async -> Void = {}) {
        self.status = status
        self.body = WorkSamples.json(body)
        self.beforeReply = beforeReply
    }

    var requests: [URLRequest] { lock.withLock { sent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { sent.append(request) }
        await beforeReply()
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        throw URLError(.unsupportedURL)
    }
}

final class WorkspaceContextTests: XCTestCase {
    private func context(
        _ relay: Relay, scope: Scope, role: WorkspaceRole = .owner, work: FeatureCapability = .init(state: .on),
        tokens: Tokens = Tokens()
    ) throws -> WorkspaceContext {
        WorkspaceContext(
            workspaceID: "ws1", userID: "user-1", role: role,
            capabilities: WorkspaceCapabilities(contractVersion: "1", features: ["work": work]),
            relay: RelayClient(
                configuration: try RelayConfiguration(
                    baseURL: URL(string: "https://relay.example.invalid/api/client/v1")!, clientID: ""),
                transport: relay),
            tokens: tokens, isCurrent: { await scope.isOpen }
        )
    }

    private func approve(_ context: WorkspaceContext) async throws -> Approval? {
        try await context.whileCurrent {
            try await $0.relay.approve(
                workspaceID: $0.workspaceID, approvalID: "ap-1", commandHash: "sha256:abc", reason: nil,
                confirmUnknownOutcome: false, idempotencyKey: "key-12345678", tokens: $0.tokens)
        }
    }

    func testAnswerReachesTheOpenWorkspace() async throws {
        let relay = Relay(body: ["approval": WorkSamples.approval(["status": "approved"])])
        let answer = try await approve(try context(relay, scope: Scope()))
        XCTAssertEqual(DecisionOutcome(.approve, answer: try XCTUnwrap(answer)), .resolved)
        XCTAssertEqual(relay.requests.first?.value(forHTTPHeaderField: "Idempotency-Key"), "key-12345678")
    }

    func testAnswerAfterLeavingTheWorkspaceIsDropped() async throws {
        let scope = Scope()
        let relay = Relay(body: ["approval": WorkSamples.approval()], beforeReply: { await scope.close() })
        let answer = try await approve(try context(relay, scope: scope))
        XCTAssertNil(answer)
        XCTAssertEqual(relay.requests.count, 1)
    }

    func testFailureAfterSignOutIsDropped() async throws {
        let scope = Scope()
        let relay = Relay(status: 401, body: WorkSamples.error("token_revoked"), beforeReply: { await scope.close() })
        let answer = try await approve(try context(relay, scope: scope))
        XCTAssertNil(answer)
    }

    func testARefusedDecisionIsNotRepeatedForAWorkspaceThatClosedDuringTheRefresh() async throws {
        let scope = Scope()
        let relay = Relay(status: 401, body: WorkSamples.error("token_expired"))
        let answer = try await approve(
            try context(relay, scope: scope, tokens: Tokens(beforeRenewal: { await scope.close() })))
        XCTAssertNil(answer)
        XCTAssertEqual(relay.requests.count, 1)
    }

    func testARefusedDecisionIsRepeatedOnceUnderTheSameKey() async throws {
        let relay = Relay(status: 401, body: WorkSamples.error("token_expired"))
        do {
            _ = try await approve(try context(relay, scope: Scope()))
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(DecisionResult(failure: error).outcome, .refused(.signedOut, reason: nil))
        }
        XCTAssertEqual(relay.requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer dfa_SYNTHETIC", "Bearer dfa_RENEWED"])
        XCTAssertEqual(relay.requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key") }, ["key-12345678", "key-12345678"])
    }

    func testADecisionIsNotSentWhenTheWorkspaceClosedDuringTheReadBeforeIt() async throws {
        let scope = Scope()
        let relay = Relay(body: ["approval": WorkSamples.approval()], beforeReply: { await scope.close() })
        let answer = try await context(relay, scope: scope).whileCurrent {
            let live = try await $0.relay.approval(
                workspaceID: $0.workspaceID, approvalID: "ap-1", scope: .mine, tokens: $0.tokens)
            return try await $0.relay.approve(
                workspaceID: $0.workspaceID, approvalID: live.id, commandHash: live.commandHash, reason: nil,
                confirmUnknownOutcome: false, idempotencyKey: "key-12345678", tokens: $0.tokens)
        }
        XCTAssertNil(answer)
        XCTAssertEqual(relay.requests.map(\.httpMethod), ["GET"])
    }

    func testNothingIsSentForAClosedWorkspace() async throws {
        let scope = Scope()
        await scope.close()
        let relay = Relay(body: ["approval": WorkSamples.approval()])
        let answer = try await approve(try context(relay, scope: scope))
        XCTAssertNil(answer)
        XCTAssertTrue(relay.requests.isEmpty)
    }

    func testRefusalKeepsItsReasonAndRequestID() async throws {
        let relay = Relay(status: 409, body: WorkSamples.error("approval_conflict", reason: "already_decided"))
        do {
            _ = try await approve(try context(relay, scope: Scope()))
            XCTFail("expected a refusal")
        } catch {
            let result = DecisionResult(failure: error)
            XCTAssertEqual(result.outcome, .resolvedElsewhere)
            XCTAssertNotNil(result.requestID)
        }
    }

    func testOffersNeedRoleAndCapability() throws {
        let relay = Relay(body: [:])
        let running = try workTask(status: "running")
        let review = try teamTask(status: "in_review")
        let all = FeatureCapability(state: .on, children: ["task_stop": .init(state: .on), "teams": .init(state: .on)])
        let full = try context(relay, scope: Scope(), work: all)
        XCTAssertTrue(full.mayDecideForWorkspace && full.mayStop(running) && full.mayReview(review))
        let member = try context(relay, scope: Scope(), role: .member, work: all)
        XCTAssertFalse(member.mayDecideForWorkspace || member.mayStop(running) || member.mayReview(review))
        let older = try context(relay, scope: Scope())
        XCTAssertFalse(older.mayStop(running) || older.mayReview(review), "unreported parts are not offered")
        let off = try context(relay, scope: Scope(), work: .init(state: .unknown("paused")))
        XCTAssertFalse(off.mayDecideForWorkspace)
    }
}
