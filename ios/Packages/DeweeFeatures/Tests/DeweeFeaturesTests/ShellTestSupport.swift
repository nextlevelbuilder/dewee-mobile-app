import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SyntheticTokens: AccessTokenProviding {
    func accessToken() async throws -> String { "dfa_SYNTHETIC" }
    func refreshAfterUnauthorized(rejected: String) async throws -> String { throw AuthError.sessionEnded(requestID: "req-ended") }
}

/// Answers each request by the end of its path. The last answer set for a route stays in place, and
/// a route can be held to let something else happen while its answer is on the way.
final class RoutedTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var answers: [String: (Int, Data)] = [:]
    private var failures: [String: URLError] = [:]
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var recorded: [URLRequest] = []

    func set(_ route: String, status: Int = 200, _ body: [String: Any]) {
        lock.withLock {
            failures[route] = nil
            answers[route] = (status, WorkSamples.json(body))
        }
    }

    func fail(_ route: String, _ code: URLError.Code) {
        lock.withLock { failures[route] = URLError(code) }
    }

    func hold(_ route: String) { lock.withLock { held[route] = [] } }

    func release(_ route: String) {
        lock.withLock { held.removeValue(forKey: route) ?? [] }.forEach { $0.resume() }
    }

    func waiting(_ route: String) -> Int { lock.withLock { held[route]?.count ?? 0 } }

    func requests(_ route: String) -> [URLRequest] {
        lock.withLock { recorded.filter { $0.url!.path.hasSuffix(route) } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url!.path
        // What was set when the request left is what it gets, however late the answer comes.
        let (failure, answer): (URLError?, (Int, Data)?) = lock.withLock {
            recorded.append(request)
            func best<Value>(_ table: [String: Value]) -> Value? {
                table.filter { path.hasSuffix($0.key) }.max { $0.key.count < $1.key.count }?.value
            }
            return (best(failures), best(answers))
        }
        await withCheckedContinuation { continuation in
            let route = lock.withLock { () -> String? in
                guard let route = held.keys.first(where: { path.hasSuffix($0) }) else { return nil }
                held[route]!.append(continuation)
                return route
            }
            if route == nil { continuation.resume() }
        }
        if let failure { throw failure }
        guard let answer else { throw URLError(.badServerResponse) }
        return (answer.1, HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        throw URLError(.unsupportedURL)
    }
}

extension XCTestCase {
    func relay(_ transport: RoutedTransport) throws -> RelayClient {
        RelayClient(
            configuration: try RelayConfiguration(
                baseURL: URL(string: "https://relay.example.invalid/api/client/v1")!, clientID: ""),
            transport: transport)
    }

    func context(
        _ transport: RoutedTransport, role: WorkspaceRole = .owner, work children: [String: CapabilityState] = [:],
        isCurrent: @escaping @Sendable () async -> Bool = { true }
    ) throws -> WorkspaceContext {
        WorkspaceContext(
            workspaceID: "ws1", userID: "user-1", role: role,
            capabilities: WorkspaceCapabilities(contractVersion: "1", features: [
                "work": .init(state: .on, children: children.mapValues { FeatureCapability.ChildCapability(state: $0) })
            ]),
            relay: try relay(transport), tokens: SyntheticTokens(), isCurrent: isCurrent)
    }

    @MainActor
    @nonobjc func eventually(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }
}
