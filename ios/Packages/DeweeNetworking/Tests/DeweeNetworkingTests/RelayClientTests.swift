import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class RelayClientTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!

    private func makeClient(_ transport: HTTPTransport) throws -> RelayClient {
        RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: ""), transport: transport)
    }

    private static let uuidV4 = try! NSRegularExpression(pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
    private static let traceparent = try! NSRegularExpression(pattern: "^00-[0-9a-f]{32}-[0-9a-f]{16}-01$")

    private func matches(_ regex: NSRegularExpression, _ value: String?) -> Bool {
        guard let value else { return false }
        return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    func testMetaSendsCorrelationHeadersAndNoAuthorization() async throws {
        let transport = RecordingTransport([.response(status: 200, body: try ConformanceFixtures.data("fixtures/http/meta-ok.json"))])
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
        let body = try ConformanceFixtures.data("fixtures/http/meta-ok.json")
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
            .response(status: 200, body: try ConformanceFixtures.data("fixtures/http/workspaces-ok.json")),
            .response(status: 200, body: try ConformanceFixtures.data("fixtures/http/capabilities-ok.json")),
        ])
        let client = try makeClient(transport)
        let tokens = StaticTokens(token: "dfa_SYNTHETIC")
        let list = try await client.workspaces(tokens: tokens)
        let caps = try await client.capabilities(workspaceID: list.workspaces[0].id, tokens: tokens)
        XCTAssertEqual(caps.state(of: "chat"), .on)
        XCTAssertEqual(transport.requests[1].url?.path, "/api/client/v1/workspaces/ws_synthetic_0001/capabilities")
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
            status: 429, body: try ConformanceFixtures.data("fixtures/http/error-rate-limited.json"),
            headers: ["X-Request-Id": "req-from-server"]
        )])
        do {
            _ = try await makeClient(transport).meta()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RelayError, .server(status: 429, code: "rate_limited", message: "Synthetic: too many requests.", retryAfterSeconds: 30, requestID: "req-from-server"))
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

    private struct Turn: Encodable { let message: String }

    private func streamEvents(_ bytes: Data) async throws -> ([ChatStreamEvent], RecordingTransport) {
        // One byte per chunk: boundaries fall inside UTF-8 sequences and between lines.
        let transport = RecordingTransport([.stream(status: 200, chunks: bytes.map { Data([$0]) })])
        let stream = try await makeClient(transport).chatStream(
            workspaceID: "ws_synthetic_0001", body: Turn(message: "hi"), tokens: StaticTokens(token: "dfa_SYNTHETIC")
        )
        var events: [ChatStreamEvent] = []
        for try await event in stream { events.append(event) }
        return (events, transport)
    }

    func testChatStreamYieldsTypedEventsSkippingUnknownOnes() async throws {
        let (events, transport) = try await streamEvents(ConformanceFixtures.data("fixtures/sse/stream-unknown-optional-field.sse"))
        XCTAssertEqual(events, [
            .started(runID: "run_synthetic_0001", sessionKey: "sess_synthetic_0001"),
            .unknown(name: "future.event"),
            .messageDelta("ok"),
            .messageCompleted(content: "Xin chào! Synthetic reply."),
        ])
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.path, "/api/client/v1/workspaces/ws_synthetic_0001/chat/stream")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(matches(Self.traceparent, request.value(forHTTPHeaderField: "traceparent")))
        XCTAssertTrue(matches(Self.uuidV4, request.value(forHTTPHeaderField: "X-Request-Id")))
    }

    func testChatStreamErrorAndStopAreTerminal() async throws {
        let (failed, _) = try await streamEvents(ConformanceFixtures.data("fixtures/sse/stream-error-ok.sse"))
        XCTAssertEqual(failed.last, .error(.init(code: "runtime_unavailable", message: nil, recoveryAction: "retry", turnAccepted: true)))
        let (stopped, _) = try await streamEvents(ConformanceFixtures.data("fixtures/sse/stream-stopped-ok.sse"))
        XCTAssertEqual(stopped.last, .stopped)
    }

    func testChatStreamWithoutTerminalFrameFails() async throws {
        let full = String(decoding: try ConformanceFixtures.data("fixtures/sse/stream-text-ok.sse"), as: UTF8.self)
        let cut = try XCTUnwrap(full.components(separatedBy: "event: message.completed").first)
        do {
            _ = try await streamEvents(Data(cut.utf8))
            XCTFail("a stream that closes without a terminal frame must fail")
        } catch let error as RelayError {
            guard case .streamEndedWithoutTerminal(let id) = error else { return XCTFail("got \(error)") }
            XCTAssertFalse(id.isEmpty)
        }
    }

    func testChatStreamMalformedKnownFrameIsSurfaced() async throws {
        let (events, _) = try await streamEvents(ConformanceFixtures.data("fixtures/sse/stream-reject-malformed-data.sse"))
        XCTAssertTrue(events.contains(.malformed(name: "message.delta")))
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
    func testAChatRefusalWithAnEndlessBodyIsReadOnlyToItsBound() async throws {
        let transport = OpenEndedTransport(status: 503, chunk: Data(repeating: 0x20, count: 1024))
        do {
            _ = try await makeClient(transport).chatStream(workspaceID: "ws", body: ["m": "x"], tokens: StaticTokens(token: "t"))
            XCTFail("expected an error")
        } catch let error as RelayError {
            XCTAssertEqual(error.status, 503)
        }
        XCTAssertEqual(transport.chunksRead, 64)
    }

    func testACancelledChatCallIsNotReportedAsARefusal() async throws {
        let transport = OpenEndedTransport(status: 403, chunk: nil)
        let client = try makeClient(transport)
        let call = Task {
            try await client.chatStream(workspaceID: "ws", body: ["m": "x"], tokens: StaticTokens(token: "t"))
        }
        while transport.chunksRead == 0 { await Task.yield() }
        call.cancel()
        do {
            _ = try await call.value
            XCTFail("expected a cancellation")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }
}

/// Answers a stream whose body never ends: `chunk` again and again, or silence.
private final class OpenEndedTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: `reads` is guarded by `lock`.
    private let lock = NSLock()
    private var reads = 0
    private let status: Int
    private let chunk: Data?

    init(status: Int, chunk: Data?) {
        self.status = status
        self.chunk = chunk
    }

    var chunksRead: Int { lock.withLock { reads } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.unsupportedURL) }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        return (response, AsyncThrowingStream {
            let count = self.lock.withLock { self.reads += 1; return self.reads }
            // A reader that never stops fails here instead of hanging the suite.
            if count > 10_000 { return nil }
            if let chunk = self.chunk { return chunk }
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return nil
        })
    }
}
