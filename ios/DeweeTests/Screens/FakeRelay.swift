import DeweeNetworking
import Foundation

typealias JSONObject = [String: Any]

/// One request the app sent. `path` leaves the workspace out: `approvals`, `chat/stream`, `me`.
struct SentRequest {
    let method: String
    let path: String
    let workspaceID: String?
    let body: JSONObject

    init(_ request: URLRequest) {
        method = request.httpMethod ?? "GET"
        let encoded = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedPath } ?? ""
        let parts = encoded.split(separator: "/").dropFirst(3).map { String($0).removingPercentEncoding ?? String($0) }
        let inWorkspace = parts.count > 2 && parts[0] == "workspaces"
        path = (inWorkspace ? parts.dropFirst(2) : parts[...]).joined(separator: "/")
        workspaceID = inWorkspace ? parts[1] : nil
        body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSONObject } ?? [:]
    }

    func text(_ field: String) -> String? { body[field] as? String }
}

enum RelayAnswer {
    case json(JSONObject, status: Int = 200)
    /// An event stream. It ends as `end` says after its last event.
    case events(String, end: StreamEnd)
    /// Never reached the server.
    case notSent
    /// The connection broke after the request was out, so its outcome is unknown.
    case lost

    enum StreamEnd { case closed, open, broken }

    static func error(_ status: Int, _ code: String, details: JSONObject = [:], more: JSONObject = [:]) -> RelayAnswer {
        let error: JSONObject = ["code": code, "message": "Refused by the test relay.", "details": details]
        return .json(["error": error].merging(more) { $1 }, status: status)
    }
}

/// The relay inside the test. It answers by path from `SampleWorkspace` unless a test set another
/// answer, and nothing leaves the process. Test-only.
final class FakeRelay: HTTPTransport, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    typealias Handler = (SentRequest) -> RelayAnswer

    private let lock = NSRecursiveLock()
    private var handlers: [String: Handler] = [:]
    private var unanswered: [String] = []
    private var offline = false

    var isOffline: Bool {
        get { lock.withLock { offline } }
        set { lock.withLock { offline = newValue } }
    }

    /// Requests nothing answered: a path the sample does not know, which a test reports.
    var unknownRequests: [String] { lock.withLock { unanswered } }

    /// Answers "METHOD path" from now on. The newest answer for a path wins.
    func on(_ route: String, _ handler: @escaping Handler) {
        lock.withLock { handlers[route] = handler }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch try answer(request) {
        case .json(let body, let status):
            return (try JSONSerialization.data(withJSONObject: body), Self.head(request, status, "application/json"))
        case .events(let text, _):
            return (Data(text.utf8), Self.head(request, 200, "text/event-stream"))
        case .notSent:
            throw URLError(.notConnectedToInternet)
        case .lost:
            throw URLError(.networkConnectionLost)
        }
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        guard case .events(let text, let end) = try answer(request) else {
            let (data, head) = try await send(request)
            return (head, AsyncThrowingStream { $0.yield(data); $0.finish() })
        }
        let body = AsyncThrowingStream<Data, Error> { continuation in
            continuation.yield(Data(text.utf8))
            switch end {
            case .closed: continuation.finish()
            case .broken: continuation.finish(throwing: URLError(.networkConnectionLost))
            case .open: break
            }
        }
        return (Self.head(request, 200, "text/event-stream"), body)
    }

    private func answer(_ request: URLRequest) throws -> RelayAnswer {
        try lock.withLock {
            if offline { throw URLError(.notConnectedToInternet) }
            let sent = SentRequest(request)
            let route = "\(sent.method) \(sent.path)"
            guard let handler = handlers[route] else {
                unanswered.append(route)
                return .error(404, "not_found")
            }
            return handler(sent)
        }
    }

    private static func head(_ request: URLRequest, _ status: Int, _ type: String) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": type, "X-Request-Id": "req_demo_0001"]
        )!
    }
}
