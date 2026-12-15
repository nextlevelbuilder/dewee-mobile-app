import DeweeCore
import Foundation

/// Supplies a current access token for authorized calls. Implemented by the auth session, which
/// owns refresh; the relay client never sees a refresh token.
public protocol AccessTokenProviding: Sendable {
    func accessToken() async throws -> String
}

/// Typed client for the Dewee client relay `/api/client/v1`.
///
/// Every request carries fresh `X-Request-Id` and `traceparent` headers; every failure maps to a
/// `RelayError` holding the request id. Wire types are hand-written in `DeweeCore` until the relay
/// publishes its schema (dewee#4257); this type is the seam generated code will slot behind.
public struct RelayClient: Sendable {
    public let configuration: RelayConfiguration
    private let transport: HTTPTransport
    private let makeCorrelation: @Sendable () -> RequestCorrelation

    public init(
        configuration: RelayConfiguration,
        transport: HTTPTransport = URLSessionTransport(),
        makeCorrelation: @escaping @Sendable () -> RequestCorrelation = { RequestCorrelation.make() }
    ) {
        self.configuration = configuration
        self.transport = transport
        self.makeCorrelation = makeCorrelation
    }

    // MARK: Routes

    /// `GET /meta`, public and unauthenticated.
    public func meta() async throws -> RelayMeta {
        try await send(method: "GET", path: ["meta"], body: nil, tokens: nil)
    }

    /// `GET /workspaces`.
    public func workspaces(tokens: AccessTokenProviding) async throws -> WorkspaceList {
        try await send(method: "GET", path: ["workspaces"], body: nil, tokens: tokens)
    }

    /// `GET /workspaces/{id}/capabilities`.
    public func capabilities(workspaceID: String, tokens: AccessTokenProviding) async throws -> WorkspaceCapabilities {
        try await send(method: "GET", path: ["workspaces", workspaceID, "capabilities"], body: nil, tokens: tokens)
    }

    /// `GET /workspaces/{id}/sessions`: the member's own app chats, one page.
    public func sessions(
        workspaceID: String, limit: Int = 20, offset: Int = 0, tokens: AccessTokenProviding
    ) async throws -> ChatSessionList {
        try await send(
            method: "GET", path: ["workspaces", workspaceID, "sessions"],
            query: [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset))],
            body: nil, tokens: tokens
        )
    }

    /// `POST /workspaces/{id}/chat/history`: one page of one own chat, read forward from `cursor`.
    public func chatHistory(
        workspaceID: String, request: ChatHistoryRequest, tokens: AccessTokenProviding
    ) async throws -> ChatHistoryPage {
        try await send(
            method: "POST", path: ["workspaces", workspaceID, "chat", "history"],
            body: try JSONEncoder().encode(request), tokens: tokens
        )
    }

    /// `POST /workspaces/{id}/chat/abort`: stops the named chat's run, and only that one.
    public func abortChat(
        workspaceID: String, request: ChatAbortRequest, tokens: AccessTokenProviding
    ) async throws -> ChatAbortResult {
        try await send(
            method: "POST", path: ["workspaces", workspaceID, "chat", "abort"],
            body: try JSONEncoder().encode(request), tokens: tokens
        )
    }

    /// `POST <path>` with a JSON body and no bearer token (the `auth/*` routes).
    public func postUnauthenticated<Body: Encodable, Response: Decodable>(
        _ path: [String], body: Body
    ) async throws -> Response {
        try await send(method: "POST", path: path, body: try JSONEncoder().encode(body), tokens: nil)
    }

    /// `POST /workspaces/{id}/chat/stream`: yields typed events until a terminal one. A body that
    /// ends without a terminal frame throws `streamEndedWithoutTerminal`. Cancelling the consuming
    /// task closes the connection.
    public func chatStream<Body: Encodable>(
        workspaceID: String, body: Body, tokens: AccessTokenProviding
    ) async throws -> AsyncThrowingStream<ChatStreamEvent, Error> {
        try await openChatStream(workspaceID: workspaceID, body: body, tokens: tokens).events
    }

    /// An open chat stream and the request id it was sent with, so a failure that arrives as a
    /// frame (`chat.error`, `chat.stopped`) still has an id a person can copy for support.
    public struct ChatStreamHandle: Sendable {
        public let requestID: String
        public let events: AsyncThrowingStream<ChatStreamEvent, Error>
    }

    /// Same as `chatStream`, also returning the request id.
    public func openChatStream<Body: Encodable>(
        workspaceID: String, body: Body, tokens: AccessTokenProviding
    ) async throws -> ChatStreamHandle {
        let encoded = try JSONEncoder().encode(body)
        let (request, correlation) = try await makeRequest(
            method: "POST", path: ["workspaces", workspaceID, "chat", "stream"], body: encoded,
            tokens: tokens, accept: "text/event-stream"
        )
        let response: HTTPURLResponse
        let chunks: AsyncThrowingStream<Data, Error>
        do {
            (response, chunks) = try await transport.stream(request)
        } catch {
            throw Self.transportError(error, requestID: correlation.requestID)
        }
        guard (200..<300).contains(response.statusCode) else {
            var body = Data()
            for try await chunk in chunks where body.count < 65_536 { body.append(chunk) }
            throw RelayError.from(status: response.statusCode, body: body, response: response, sentRequestID: correlation.requestID)
        }
        let events = AsyncThrowingStream<ChatStreamEvent, Error> { continuation in
            let task = Task {
                var parser = SSEParser()
                do {
                    for try await chunk in chunks {
                        for frame in try parser.feed(chunk) {
                            let event = ChatStreamEvent(frame: frame)
                            continuation.yield(event)
                            if event.isTerminal {
                                continuation.finish()
                                return
                            }
                        }
                    }
                    continuation.finish(throwing: RelayError.streamEndedWithoutTerminal(requestID: correlation.requestID))
                } catch {
                    continuation.finish(throwing: Self.transportError(error, requestID: correlation.requestID))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ChatStreamHandle(requestID: correlation.requestID, events: events)
    }

    // MARK: Plumbing

    private func send<Response: Decodable>(
        method: String, path: [String], query: [URLQueryItem] = [], body: Data?, tokens: AccessTokenProviding?
    ) async throws -> Response {
        let (request, correlation) = try await makeRequest(
            method: method, path: path, query: query, body: body, tokens: tokens, accept: "application/json"
        )
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw Self.transportError(error, requestID: correlation.requestID)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw RelayError.from(status: response.statusCode, body: data, response: response, sentRequestID: correlation.requestID)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw RelayError.decoding(requestID: correlation.requestID)
        }
    }

    private func makeRequest(
        method: String, path: [String], query: [URLQueryItem] = [], body: Data?, tokens: AccessTokenProviding?, accept: String
    ) async throws -> (URLRequest, RequestCorrelation) {
        var url = try configuration.url(path)
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
            if let withQuery = components.url { url = withQuery }
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let tokens {
            let token = try await tokens.accessToken()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let correlation = makeCorrelation()
        correlation.apply(to: &request)
        return (request, correlation)
    }

    private static func transportError(_ error: Error, requestID: String) -> Error {
        if error is RelayError || error is CancellationError { return error }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : RelayError.transport(code: urlError.code.rawValue, requestID: requestID)
        }
        return RelayError.transport(code: URLError.unknown.rawValue, requestID: requestID)
    }
}
