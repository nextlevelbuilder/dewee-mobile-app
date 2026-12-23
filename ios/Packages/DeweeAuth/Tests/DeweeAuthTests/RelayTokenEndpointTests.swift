@testable import DeweeAuth
import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Scripted transport for the token routes. Test-only.
private final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    private let lock = NSLock()
    private var replies: [(Int, Data)]
    private var recorded: [URLRequest] = []

    init(_ replies: [(Int, Data)]) { self.replies = replies }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, Data) in
            recorded.append(request)
            return replies.removeFirst()
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        throw URLError(.unsupportedURL)
    }
}

final class RelayTokenEndpointTests: XCTestCase {
    private func endpoint(_ transport: ScriptedTransport) throws -> RelayTokenEndpoint {
        let configuration = try RelayConfiguration(baseURL: URL(string: "https://relay.staging.example.invalid/api/client/v1")!, clientID: "dewee-ios")
        return RelayTokenEndpoint(client: RelayClient(configuration: configuration, transport: transport), clientID: "dewee-ios")
    }

    private func body(_ request: URLRequest) throws -> [String: String] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
    }

    private func assertTokenRouteHeaders(_ request: URLRequest, path: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(request.httpMethod, "POST", file: file, line: line)
        XCTAssertEqual(request.url?.path, path, file: file, line: line)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), "token routes carry no bearer", file: file, line: line)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json", file: file, line: line)
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Request-Id"), file: file, line: line)
        XCTAssertNotNil(request.value(forHTTPHeaderField: "traceparent"), file: file, line: line)
    }

    func testExchangeRefreshAndRevokeSendOnlyDocumentedKeys() async throws {
        let transport = ScriptedTransport([
            (200, try ConformanceFixtures.data("fixtures/http/auth-exchange-ok.json")),
            (200, try ConformanceFixtures.data("fixtures/http/auth-refresh-ok.json")),
            (200, Data(#"{"revoked":true}"#.utf8)),
        ])
        let endpoint = try endpoint(transport)

        let exchanged = try await endpoint.exchange(code: "dfc_SYNTHETIC", verifier: "verifier", redirectURI: "https://sso.staging.example.invalid/mobile/callback")
        XCTAssertEqual(exchanged.expiresIn, 900)
        let refreshed = try await endpoint.refresh(refreshToken: exchanged.refreshToken)
        XCTAssertEqual(refreshed.refreshToken, "dfr_SYNTHETIC_refresh_rotated")
        try await endpoint.revoke(token: refreshed.refreshToken)

        let requests = transport.requests
        assertTokenRouteHeaders(requests[0], path: "/api/client/v1/auth/exchange")
        XCTAssertEqual(try body(requests[0]), [
            "grant_type": "authorization_code", "code": "dfc_SYNTHETIC", "code_verifier": "verifier",
            "redirect_uri": "https://sso.staging.example.invalid/mobile/callback", "client_id": "dewee-ios",
        ])
        assertTokenRouteHeaders(requests[1], path: "/api/client/v1/auth/refresh")
        XCTAssertEqual(try body(requests[1]), ["refresh_token": exchanged.refreshToken, "client_id": "dewee-ios"])
        assertTokenRouteHeaders(requests[2], path: "/api/client/v1/auth/revoke")
        XCTAssertEqual(try body(requests[2]), ["token": refreshed.refreshToken, "token_type_hint": "refresh_token", "client_id": "dewee-ios"])
    }

    func testNonBearerTokenTypeIsRefused() async throws {
        let transport = ScriptedTransport([(200, try ConformanceFixtures.data("fixtures/http/auth-reject-token-type.json"))])
        do {
            _ = try await endpoint(transport).refresh(refreshToken: "r")
            XCTFail("a non-Bearer grant must be refused")
        } catch let error as RelayError {
            guard case .decoding = error else { return XCTFail("got \(error)") }
        }
    }

    func testReplayEnvelopeThroughTheRealEndpointSignsOut() async throws {
        let transport = ScriptedTransport([(401, try ConformanceFixtures.data("fixtures/http/error-refresh-replay-revoked.json"))])
        let clock = TestClock()
        let store = MemoryTokenStore(Credentials(accessToken: "a", refreshToken: "spent", accessTokenExpiresAt: clock.now, scope: ""))
        let session = AuthSession(store: store, endpoint: try endpoint(transport), now: { clock.now })
        try await session.restore()
        do {
            _ = try await session.accessToken()
            XCTFail("expected sessionEnded")
        } catch let error as AuthError {
            guard case .sessionEnded(let requestID) = error else { return XCTFail("got \(error)") }
            XCTAssertNotNil(requestID)
        }
        XCTAssertNil(store.current)
        let state = await session.state
        XCTAssertEqual(state, .signedOut(.sessionEnded))
    }

    func testServerErrorThroughTheRealEndpointKeepsCredentials() async throws {
        let transport = ScriptedTransport([(503, Data(#"{"error":{"code":"runtime_unavailable","message":"x"}}"#.utf8))])
        let clock = TestClock()
        let original = Credentials(accessToken: "a", refreshToken: "live", accessTokenExpiresAt: clock.now, scope: "")
        let store = MemoryTokenStore(original)
        let session = AuthSession(store: store, endpoint: try endpoint(transport), now: { clock.now })
        try await session.restore()
        do {
            _ = try await session.accessToken()
            XCTFail("expected refreshUnavailable")
        } catch let error as AuthError {
            guard case .refreshUnavailable = error else { return XCTFail("got \(error)") }
        }
        XCTAssertEqual(store.current, original)
    }
}
