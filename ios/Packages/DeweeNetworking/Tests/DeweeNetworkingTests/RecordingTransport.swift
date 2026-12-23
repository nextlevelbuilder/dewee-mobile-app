import DeweeNetworking
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Test transport that records requests and answers from a script. Not shipped in the app.
final class RecordingTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`.
    enum Reply {
        case response(status: Int, body: Data, headers: [String: String] = [:])
        case failure(Error)
        case stream(status: Int, chunks: [Data])
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var recorded: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    private func next(_ request: URLRequest) -> Reply {
        lock.lock(); defer { lock.unlock() }
        recorded.append(request)
        precondition(!replies.isEmpty, "RecordingTransport: unexpected request \(request.url?.absoluteString ?? "")")
        return replies.removeFirst()
    }

    private static func response(_ request: URLRequest, _ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch next(request) {
        case .response(let status, let body, let headers): return (body, Self.response(request, status, headers))
        case .failure(let error): throw error
        case .stream(let status, let chunks): return (chunks.reduce(Data(), +), Self.response(request, status, [:]))
        }
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let reply = next(request)
        let status: Int
        let chunks: [Data]
        switch reply {
        case .failure(let error): throw error
        case .response(let s, let body, _): status = s; chunks = [body]
        case .stream(let s, let c): status = s; chunks = c
        }
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            chunks.forEach { continuation.yield($0) }
            continuation.finish()
        }
        return (Self.response(request, status, [:]), stream)
    }
}

struct StaticTokens: AccessTokenProviding {
    let token: String
    func accessToken() async throws -> String { token }
    func refreshAfterUnauthorized(rejected: String) async throws -> String { throw RefreshRefused() }
}

struct RefreshRefused: Error {}

/// Hands out `first`, then the next of `fresh` each time a token was refused. Tests only.
actor RenewingTokens: AccessTokenProviding {
    private var current: String
    private var fresh: [String]
    private(set) var rejected: [String] = []

    init(first: String, fresh: [String]) {
        current = first
        self.fresh = fresh
    }

    func accessToken() async throws -> String { current }

    func refreshAfterUnauthorized(rejected: String) async throws -> String {
        self.rejected.append(rejected)
        guard !fresh.isEmpty else { throw RefreshRefused() }
        current = fresh.removeFirst()
        return current
    }
}
