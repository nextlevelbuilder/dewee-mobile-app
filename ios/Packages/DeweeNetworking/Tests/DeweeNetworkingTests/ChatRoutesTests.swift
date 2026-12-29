import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ChatRoutesTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!
    private let tokens = StaticTokens(token: "dfa_SYNTHETIC")

    private func makeClient(_ transport: RecordingTransport) throws -> RelayClient {
        RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: ""), transport: transport)
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testSessionsSendsPagingQueryAndBearer() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("fixtures/http/sessions-ok.json"))])
        let list = try await makeClient(transport).sessions(workspaceID: "ws_synthetic_0001", limit: 50, offset: 0, tokens: tokens)
        XCTAssertEqual(list.sessions.count, 2)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        let components = try XCTUnwrap(URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/api/client/v1/workspaces/ws_synthetic_0001/sessions")
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "offset", value: "0")])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer dfa_SYNTHETIC")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Request-Id"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "traceparent"))
    }

    func testHistoryPostsSessionKeyCursorAndLimit() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("fixtures/http/chat-history-ok.json"))])
        let page = try await makeClient(transport).chatHistory(
            workspaceID: "ws_synthetic_0001",
            request: ChatHistoryRequest(sessionKey: "agent:super-agent:app:direct:usr_synthetic_0001-a1", cursor: "4", limit: 200),
            tokens: tokens
        )
        XCTAssertEqual(page.nextCursor, "4")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/client/v1/workspaces/ws_synthetic_0001/chat/history")
        let sent = try body(request)
        XCTAssertEqual(Set(sent.keys), ["session_key", "cursor", "limit"])
        XCTAssertEqual(sent["cursor"] as? String, "4")
    }

    func testAbortPostsOnlyTheStoppedChat() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("fixtures/http/chat-abort-ok.json"))])
        let result = try await makeClient(transport).abortChat(
            workspaceID: "ws_synthetic_0001",
            request: ChatAbortRequest(sessionKey: "session-b", runID: "run-b"),
            tokens: tokens
        )
        XCTAssertTrue(result.aborted)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.path, "/api/client/v1/workspaces/ws_synthetic_0001/chat/abort")
        let sent = try body(request)
        XCTAssertEqual(sent["session_key"] as? String, "session-b")
        XCTAssertEqual(sent["run_id"] as? String, "run-b")
        XCTAssertEqual(sent.count, 2)
    }

    func testAbortAnswerWithoutAbortedIsADecodingError() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("fixtures/http/chat-abort-reject-missing-aborted.json"))])
        do {
            _ = try await makeClient(transport).abortChat(
                workspaceID: "ws", request: ChatAbortRequest(sessionKey: "s", runID: nil), tokens: tokens
            )
            XCTFail("a malformed answer must not read as a confirmed stop")
        } catch let error as RelayError {
            guard case .decoding(let id) = error else { return XCTFail("got \(error)") }
            XCTAssertFalse(id.isEmpty)
        }
    }

    func testOpenChatStreamExposesTheRequestIDItSent() async throws {
        let transport = RecordingTransport([.stream(status: 200, chunks: [try ConformanceFixtures.data("fixtures/sse/stream-error-ok.sse")])])
        let handle = try await makeClient(transport).openChatStream(
            workspaceID: "ws", body: ChatTurnRequest(message: "Xin chào", sessionKey: nil), tokens: tokens
        )
        XCTAssertEqual(handle.requestID, transport.requests.first?.value(forHTTPHeaderField: "X-Request-Id"))
        var last: ChatStreamEvent?
        for try await event in handle.events { last = event }
        guard case .error(let failure) = last else { return XCTFail("got \(String(describing: last))") }
        XCTAssertTrue(failure.turnAccepted)
        let sent = try body(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(sent.count, 1, "a new chat sends no session_key")
        XCTAssertEqual(sent["message"] as? String, "Xin chào")
    }

    func testUnsafeWorkspaceIDIsRefusedForChatRoutes() async throws {
        let transport = RecordingTransport([])
        let client = try makeClient(transport)
        do {
            _ = try await client.sessions(workspaceID: "../x", tokens: tokens)
            XCTFail("accepted an unsafe id")
        } catch {
            XCTAssertEqual(error as? RelayError, .invalidInput("path segment"))
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }
}

final class SetupActionRoutesTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!
    private let tokens = StaticTokens(token: "dfa_SYNTHETIC")

    private func makeClient(_ transport: RecordingTransport) throws -> RelayClient {
        RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: ""), transport: transport)
    }

    private func golden(_ name: String) throws -> Data {
        let file = try XCTUnwrap(JSONSerialization.jsonObject(
            with: ConformanceFixtures.data("fixtures/upstream/\(name).json")) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: XCTUnwrap(file["body"]))
    }

    func testCardsOfOneChatAreAskedWithItsKey() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try golden("actions-list-ok"))])
        _ = try await makeClient(transport).setupActions(workspaceID: "ws", sessionKey: "agent:a+b", tokens: tokens)
        let url = try XCTUnwrap(transport.requests.first?.url?.absoluteString)
        XCTAssertTrue(url.hasSuffix("/workspaces/ws/actions?session_key=agent%3Aa%2Bb"), url)
    }

    func testAConsoleOnlyConflictCarriesTheCardAndTheLink() async throws {
        let transport = RecordingTransport([.response(status: 409, body: try golden("actions-respond-console-required"))])
        do {
            _ = try await makeClient(transport).respondSetupAction(
                workspaceID: "ws", actionID: "a1", response: .connectionTest, tokens: tokens)
            XCTFail("a refusal is not an answer")
        } catch let refusal as SetupActionRefusal {
            XCTAssertEqual(refusal.code, "console_required")
            XCTAssertEqual(refusal.card?.kind, .secretRequest)
            XCTAssertEqual(refusal.consoleURL, "https://console.example/workspaces/wsp-1")
        }
    }

    func testAHandOverRefusedWithAReasonSaysWhy() async throws {
        let transport = RecordingTransport(
            [.stream(status: 409, chunks: [try golden("error-hand-over-already-sent")])])
        do {
            _ = try await makeClient(transport).openChatTurn(
                workspaceID: "ws", request: ChatTurnRequest(continuing: "a1", sessionKey: "s", agentKey: nil), tokens: tokens)
            XCTFail("refused")
        } catch let refusal as ChatContinuationRefusal {
            XCTAssertEqual(refusal.reason, "continuation_sent")
        }
    }
}
