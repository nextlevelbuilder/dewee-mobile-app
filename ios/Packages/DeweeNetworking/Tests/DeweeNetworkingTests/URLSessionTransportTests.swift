import DeweeCore
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// Serves canned bodies to a real `URLSession`, so `URLSessionTransport` runs its actual code path.
final class StubURLProtocol: URLProtocol {
    struct Stub {
        let status: Int
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [String: Stub] = [:] // guarded by `lock`
    nonisolated(unsafe) private static var seen: [URLRequest] = []     // guarded by `lock`

    static func set(_ path: String, _ stub: Stub) { lock.withLock { stubs[path] = stub } }
    static var requests: [URLRequest] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let stub = Self.lock.withLock { () -> Stub? in
            Self.seen.append(request)
            return Self.stubs[request.url?.path ?? ""]
        }
        guard let stub, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Deliver in small pieces, like a network would.
        var offset = 0
        while offset < stub.body.count {
            let end = min(offset + 5, stub.body.count)
            client?.urlProtocol(self, didLoad: stub.body.subdata(in: offset..<end))
            offset = end
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class URLSessionTransportTests: XCTestCase {
    private func makeClient() throws -> RelayClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let transport = URLSessionTransport(session: URLSession(configuration: configuration))
        return RelayClient(
            configuration: try RelayConfiguration(baseURL: URL(string: "https://relay.stub.invalid/api/client/v1")!, clientID: ""),
            transport: transport
        )
    }

    func testSendDeliversBodyAndHeadersThroughURLSession() async throws {
        StubURLProtocol.set("/api/client/v1/meta", .init(status: 200, body: try ConformanceFixtures.data("fixtures/http/meta-ok.json")))
        let meta = try await makeClient().meta()
        XCTAssertEqual(meta.contractVersion, "2026-12-03")
        let request = try XCTUnwrap(StubURLProtocol.requests.last { $0.url?.path == "/api/client/v1/meta" })
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Request-Id"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "traceparent"))
    }

    func testStreamDeliversSSEThroughURLSession() async throws {
        StubURLProtocol.set(
            "/api/client/v1/workspaces/ws_synthetic_0001/chat/stream",
            .init(status: 200, body: try ConformanceFixtures.data("fixtures/sse/stream-text-ok.sse"))
        )
        let stream = try await makeClient().chatStream(
            workspaceID: "ws_synthetic_0001", body: ["message": "hi"], tokens: StaticTokens(token: "dfa_SYNTHETIC")
        )
        var events: [ChatStreamEvent] = []
        for try await event in stream { events.append(event) }
        XCTAssertEqual(events.last, .messageCompleted(content: "Xin chào! Synthetic reply."))
        XCTAssertEqual(events.filter { if case .messageDelta = $0 { return true } else { return false } }.count, 2)
    }

    func testUnreachableHostIsTypedOffline() async throws {
        do {
            _ = try await makeClient().workspaces(tokens: StaticTokens(token: "t"))
            XCTFail("expected a transport error")
        } catch let error as RelayError {
            XCTAssertTrue(error.isOffline, "\(error)")
        }
    }
}
