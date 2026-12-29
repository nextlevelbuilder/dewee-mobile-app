import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers by method and path, one answer after another; the last one stays. Reads and writes that
/// share a path are told apart.
final class QueuedTransport: HTTPTransport, @unchecked Sendable {
    enum Answer: @unchecked Sendable {
        case json(Int, [String: Any])
        case fail(URLError.Code)
    }

    // @unchecked: all mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var answers: [String: [Answer]] = [:]
    private var recorded: [URLRequest] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var heldKey: String?

    /// - Parameter key: the method and the end of the path, such as `POST account/deletion`.
    func on(_ key: String, _ answers: Answer...) { lock.withLock { self.answers[key] = answers } }

    func hold(_ key: String) { lock.withLock { heldKey = key } }

    func release() {
        lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            heldKey = nil
            defer { waiters = [] }
            return waiters
        }.forEach { $0.resume() }
    }

    var isWaiting: Bool { lock.withLock { !waiters.isEmpty } }

    func requests(_ key: String) -> [URLRequest] { lock.withLock { recorded.filter { Self.matches($0, key) } } }

    private static func matches(_ request: URLRequest, _ key: String) -> Bool {
        let parts = key.split(separator: " ", maxSplits: 1)
        return request.httpMethod == String(parts[0]) && request.url!.path.hasSuffix("/" + parts[1])
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer: Answer? = lock.withLock {
            recorded.append(request)
            guard let key = answers.keys.filter({ Self.matches(request, $0) }).max(by: { $0.count < $1.count }),
                  let first = answers[key]!.first else { return nil }
            if answers[key]!.count > 1 { answers[key]!.removeFirst() }
            return first
        }
        await withCheckedContinuation { continuation in
            let isHeld = lock.withLock { () -> Bool in
                guard let heldKey, Self.matches(request, heldKey) else { return false }
                waiters.append(continuation)
                return true
            }
            if !isHeld { continuation.resume() }
        }
        switch answer {
        case .json(let status, let body):
            return (WorkSamples.json(body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        case .fail(let code): throw URLError(code)
        case nil: throw URLError(.badServerResponse)
        }
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        throw URLError(.unsupportedURL)
    }
}

struct FailingTokens: AccessTokenProviding {
    let error: AuthError
    func accessToken() async throws -> String { throw error }
    func refreshAfterUnauthorized(rejected: String) async throws -> String { throw error }
}

/// A sign-in or workspace that a test can end from any task.
final class Flag: @unchecked Sendable {
    // @unchecked: `value` is guarded by `lock`.
    private let lock = NSLock()
    private var value = true
    var isOn: Bool { lock.withLock { value } }
    func end() { lock.withLock { value = false } }
}

func refusal(_ code: String, details: [String: Any] = [:]) -> [String: Any] {
    ["error": ["code": code, "message": "m", "details": details]]
}

extension URLRequest {
    var jsonBody: [String: Any] {
        httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    func queryValue(_ name: String) -> String? {
        URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }
}

extension XCTestCase {
    func client(_ transport: HTTPTransport) throws -> RelayClient {
        RelayClient(
            configuration: try RelayConfiguration(
                baseURL: URL(string: "https://relay.example.invalid/api/client/v1")!, clientID: ""),
            transport: transport)
    }

    func workspace(
        _ transport: HTTPTransport, role: WorkspaceRole = .owner,
        capabilities: WorkspaceCapabilities = WorkspaceCapabilities(contractVersion: "1", features: [:]),
        tokens: AccessTokenProviding = SyntheticTokens(), current: Flag = Flag()
    ) throws -> WorkspaceContext {
        WorkspaceContext(
            workspaceID: "ws1", userID: "user-1", role: role, capabilities: capabilities,
            relay: try client(transport), tokens: tokens, isCurrent: { current.isOn })
    }
}
