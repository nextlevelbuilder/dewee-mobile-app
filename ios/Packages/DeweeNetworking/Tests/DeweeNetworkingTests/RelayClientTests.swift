import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest

final class RelayClientTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!

    private func makeClient(_ transport: RecordingTransport) throws -> RelayClient {
        RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: ""), transport: transport)
    }

    private static let uuidV4 = try! NSRegularExpression(pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
    private static let traceparent = try! NSRegularExpression(pattern: "^00-[0-9a-f]{32}-[0-9a-f]{16}-01$")

    private func matches(_ regex: NSRegularExpression, _ value: String?) -> Bool {
        guard let value else { return false }
        return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    func testMetaSendsCorrelationHeadersAndNoAuthorization() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("relay/meta.json"))])
        let meta = try await makeClient(transport).meta()
        XCTAssertEqual(meta.contractVersion, "2026-12-03")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://relay.staging.example.invalid/api/client/v1/meta")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertTrue(matches(Self.uuidV4, request.value(forHTTPHeaderField: "X-Request-Id")))
        XCTAssertTrue(matches(Self.traceparent, request.value(forHTTPHeaderField: "traceparent")))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testEveryRequestGetsFreshCorrelation() async throws {
        let body = try ConformanceFixtures.data("relay/meta.json")
        let transport = RecordingTransport([.response(status: 200, body: body), .response(status: 200, body: body)])
        let client = try makeClient(transport)
        _ = try await client.meta()
        _ = try await client.meta()
        let ids = transport.requests.map { $0.value(forHTTPHeaderField: "X-Request-Id") }
        let traces = transport.requests.map { $0.value(forHTTPHeaderField: "traceparent") }
        XCTAssertNotEqual(ids[0], ids[1])
        XCTAssertNotEqual(traces[0], traces[1])
    }

    func testAuthorizedRoutesSendBearerAndCorrelation() async throws {
        let transport = RecordingTransport([
            .response(status: 200, body: try ConformanceFixtures.data("relay/workspaces.json")),
            .response(status: 200, body: try ConformanceFixtures.data("relay/capabilities.json")),
        ])
        let client = try makeClient(transport)
        let tokens = StaticTokens(token: "dfa_SYNTHETIC")
        let list = try await client.workspaces(tokens: tokens)
        let caps = try await client.capabilities(workspaceID: list.workspaces[0].id, tokens: tokens)
        XCTAssertEqual(caps.state(of: "chat"), .on)
        XCTAssertEqual(transport.requests[1].url?.path, "/api/client/v1/workspaces/ws_synthetic_alpha/capabilities")
        for request in transport.requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer dfa_SYNTHETIC")
            XCTAssertTrue(matches(Self.uuidV4, request.value(forHTTPHeaderField: "X-Request-Id")))
            XCTAssertTrue(matches(Self.traceparent, request.value(forHTTPHeaderField: "traceparent")))
        }
    }

    func testUnsafeWorkspaceIDIsRefusedBeforeSending() async throws {
        let transport = RecordingTransport([])
        let client = try makeClient(transport)
        for bad in ["", "..", "a/b", "a?b", "a%2Fb", "a b"] {
            do {
                _ = try await client.capabilities(workspaceID: bad, tokens: StaticTokens(token: "t"))
                XCTFail("accepted \(bad)")
            } catch {
                XCTAssertEqual(error as? RelayError, .invalidInput("path segment"))
            }
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testErrorEnvelopeMapsToTypedErrorWithEchoedRequestID() async throws {
        let transport = RecordingTransport([.response(
            status: 429, body: try ConformanceFixtures.data("relay/error-envelope.json"),
            headers: ["X-Request-Id": "req-from-server"]
        )])
        do {
            _ = try await makeClient(transport).meta()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RelayError, .server(status: 429, code: "rate_limited", message: "Too many requests.", retryAfterSeconds: 12, requestID: "req-from-server"))
        }
    }

    func testErrorWithoutEnvelopeKeepsSentRequestID() async throws {
        let transport = RecordingTransport([.response(status: 404, body: Data("<html>not found</html>".utf8))])
        do {
            _ = try await makeClient(transport).meta()
            XCTFail("expected an error")
        } catch let error as RelayError {
            let sent = transport.requests.first?.value(forHTTPHeaderField: "X-Request-Id")
            XCTAssertEqual(error, .unexpectedStatus(status: 404, requestID: try XCTUnwrap(sent)))
            XCTAssertEqual(error.requestID, sent)
        }
    }

    func testOfflineAndDecodingFailuresAreTyped() async throws {
        let transport = RecordingTransport([
            .failure(URLError(.notConnectedToInternet)),
            .response(status: 200, body: Data("{}".utf8)),
        ])
        let client = try makeClient(transport)
        do {
            _ = try await client.meta()
            XCTFail("expected offline")
        } catch let error as RelayError {
            XCTAssertTrue(error.isOffline)
            XCTAssertNotNil(error.requestID)
        }
        do {
            _ = try await client.meta()
            XCTFail("expected decoding error")
        } catch let error as RelayError {
            guard case .decoding = error else { return XCTFail("got \(error)") }
            XCTAssertFalse(error.isOffline)
        }
    }

    func testChatStreamYieldsTypedEventsAndStopsAtTerminal() async throws {
        let fixture = try ConformanceFixtures.data("relay/chat-stream.sse")
        // Feed one byte per chunk to exercise boundaries inside UTF-8 sequences and CRLF pairs.
        let transport = RecordingTransport([.stream(status: 200, chunks: fixture.map { Data([$0]) })])
        struct Turn: Encodable { let message: String }
        let stream = try await makeClient(transport).chatStream(
            workspaceID: "ws_synthetic_alpha", body: Turn(message: "hi"), tokens: StaticTokens(token: "dfa_SYNTHETIC")
        )
        var events: [ChatStreamEvent] = []
        for try await event in stream { events.append(event) }
        XCTAssertEqual(events, [
            .started(runID: "run_synthetic_1", sessionKey: "sess_synthetic"),
            .messageDelta("Xin chào"),
            .messageDelta(", thế giới"),
            .unknown(name: "reasoning.galaxy"),
            .malformed(name: "thinking.delta"),
            .messageCompleted(content: "Xin chào, thế giới"),
        ])
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "traceparent"))
    }

    func testChatStreamRefusalIsTypedError() async throws {
        let transport = RecordingTransport([.response(status: 403, body: Data(#"{"error":{"code":"forbidden","message":"No."}}"#.utf8))])
        do {
            _ = try await makeClient(transport).chatStream(workspaceID: "ws", body: ["m": "x"], tokens: StaticTokens(token: "t"))
            XCTFail("expected an error")
        } catch let error as RelayError {
            XCTAssertEqual(error.status, 403)
        }
    }
}
