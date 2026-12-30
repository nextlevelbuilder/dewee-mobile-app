import DeweeCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Supplies a current access token for authorized calls. Implemented by the auth session, which
/// owns refresh; the relay client never sees a refresh token.
public protocol AccessTokenProviding: Sendable {
    func accessToken() async throws -> String

    /// A token to use after the server refused `rejected`: the current one when `rejected` is older,
    /// otherwise a fresh one. Many refusals of one token cause one refresh. Throws when the refresh
    /// is refused (the sign-in ended) or could not be made (the sign-in is kept).
    func refreshAfterUnauthorized(rejected: String) async throws -> String
}

/// Typed client for the Dewee client relay `/api/client/v1`.
///
/// Every request carries fresh `X-Request-Id` and `traceparent` headers; every failure maps to a
/// `RelayError` holding the request id, or to a `RelayRefusal` where the relay explains a refused
/// decision. A request whose access token the server refused is sent once more with a fresh token,
/// under the same request id and idempotency key: the server checks the token before it does
/// anything, so the refused request had no effect. No other failure repeats a request here.
/// Wire types are hand-written in `DeweeCore`; the seam is this type.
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

    /// `GET /workspaces/{id}/sessions`: the member's own app chats, one page, optionally only
    /// those with one agent.
    public func sessions(
        workspaceID: String, limit: Int = 20, offset: Int = 0, agentKey: String? = nil, tokens: AccessTokenProviding
    ) async throws -> ChatSessionList {
        try await send(
            method: "GET", path: ["workspaces", workspaceID, "sessions"],
            query: [
                URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset)),
            ] + RelayInput.query([("agent_key", agentKey)]),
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

    /// Same as `ChatStreamHandle`, with the files a finished reply delivered beside each event.
    public struct ChatTurnHandle: Sendable {
        public let requestID: String
        public let updates: AsyncThrowingStream<ChatStreamUpdate, Error>
    }

    /// Same as `chatStream`, also returning the request id.
    public func openChatStream<Body: Encodable>(
        workspaceID: String, body: Body, tokens: AccessTokenProviding
    ) async throws -> ChatStreamHandle {
        let (requestID, events) = try await openStream(workspaceID: workspaceID, body: body, tokens: tokens) {
            (ChatStreamEvent(frame: $0), ChatStreamEvent(frame: $0).isTerminal)
        }
        return ChatStreamHandle(requestID: requestID, events: events)
    }

    /// Same as `openChatStream`, for a screen that shows delivered files. A message the relay would
    /// refuse for its agent key or attachments is refused before anything is sent.
    public func openChatTurn(
        workspaceID: String, request: ChatTurnRequest, tokens: AccessTokenProviding
    ) async throws -> ChatTurnHandle {
        guard request.isSendable else { throw RelayError.invalidInput("chat message") }
        let (requestID, updates) = try await openStream(
            workspaceID: workspaceID, body: request, tokens: tokens, isContinuation: request.setupActionID != nil
        ) {
            let update = ChatStreamUpdate(frame: $0)
            return (update, update.event.isTerminal)
        }
        return ChatTurnHandle(requestID: requestID, updates: updates)
    }

    private func openStream<Body: Encodable, Element: Sendable>(
        workspaceID: String, body: Body, tokens: AccessTokenProviding, isContinuation: Bool = false,
        read: @escaping @Sendable (SSEFrame) -> (element: Element, isTerminal: Bool)
    ) async throws -> (String, AsyncThrowingStream<Element, Error>) {
        let call = RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "chat", "stream"],
            body: try JSONEncoder().encode(body), accept: "text/event-stream", timeout: Self.streamIdleTimeout
        )
        let made = try await makeRequest(call, tokens: tokens)
        let sentID = made.correlation.requestID
        let chunks: AsyncThrowingStream<Data, Error>
        do {
            chunks = try await openChunks(made.request, sentID: sentID, isContinuation: isContinuation)
        } catch let error as RelayError {
            guard let renewed = try await renewed(made, tokens: tokens, after: error) else { throw error }
            chunks = try await openChunks(renewed, sentID: sentID, isContinuation: isContinuation)
        }
        let elements = AsyncThrowingStream<Element, Error> { continuation in
            let task = Task {
                var parser = SSEParser()
                do {
                    for try await chunk in chunks {
                        for frame in try parser.feed(chunk) {
                            let (element, isTerminal) = read(frame)
                            continuation.yield(element)
                            if isTerminal {
                                continuation.finish()
                                return
                            }
                        }
                    }
                    continuation.finish(throwing: RelayError.streamEndedWithoutTerminal(requestID: sentID))
                } catch {
                    continuation.finish(throwing: Self.transportError(error, requestID: sentID))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (sentID, elements)
    }

    /// Opens a stream, or throws why the server did not take the request.
    private func openChunks(
        _ request: URLRequest, sentID: String, isContinuation: Bool
    ) async throws -> AsyncThrowingStream<Data, Error> {
        let response: HTTPURLResponse
        let chunks: AsyncThrowingStream<Data, Error>
        do {
            (response, chunks) = try await transport.stream(request)
        } catch {
            throw Self.transportError(error, requestID: sentID)
        }
        guard (200..<300).contains(response.statusCode) else {
            let body = await Self.refusalBody(chunks)
            try Task.checkCancellation()
            let error = RelayError.from(status: response.statusCode, body: body, response: response, sentRequestID: sentID)
            // Only the turn that hands over a card's answer is refused with a reason.
            if isContinuation, response.statusCode == 409,
               let reason = (try? JSONDecoder().decode(RelayErrorEnvelope.self, from: body))?.error.reason {
                throw ChatContinuationRefusal(relayError: error, reason: reason)
            }
            throw error
        }
        return chunks
    }

    /// The start of a refusal's body; the envelope is far smaller than the bound. An answer cut off
    /// on the way is still a refusal, and what arrived says as much as it can.
    private static func refusalBody(_ chunks: AsyncThrowingStream<Data, Error>) async -> Data {
        let limit = 65_536
        var body = Data()
        do {
            for try await chunk in chunks {
                body.append(chunk.prefix(limit - body.count))
                if body.count >= limit { break }
            }
        } catch {}
        return body
    }

    // MARK: Plumbing

    /// The longest silence inside a chat stream: an agent at work may send nothing for a while.
    static let streamIdleTimeout: TimeInterval = 90

    /// The most a JSON answer may hold.
    static let maxJSONBytes = 16 * 1024 * 1024

    private func send<Response: Decodable>(
        method: String, path: [String], query: [URLQueryItem] = [], body: Data?, tokens: AccessTokenProviding?
    ) async throws -> Response {
        try await send(RelayCall(method: method, path: path, query: query, body: body), tokens: tokens)
    }

    func send<Response: Decodable>(_ call: RelayCall, tokens: AccessTokenProviding?) async throws -> Response {
        let answer = try await perform(call, tokens: tokens)
        return try Self.decode(answer)
    }

    /// A decision or another write the relay may refuse with the live state of its subject. A 409,
    /// and any refusal that gives a machine-readable reason, throws `RelayRefusal`.
    func decide<Response: Decodable, Live: Decodable & Equatable & Sendable>(
        _ call: RelayCall, liveKey: String, live: Live.Type, tokens: AccessTokenProviding
    ) async throws -> Response {
        let answer = try await perform(call, tokens: tokens, refusal: { status, body, error in
            RelayRefusal<Live>(status: status, body: body, liveKey: liveKey, error: error)
        })
        return try Self.decode(answer)
    }

    struct Answer {
        let data: Data
        let response: HTTPURLResponse
        let requestID: String
    }

    func perform(
        _ call: RelayCall, tokens: AccessTokenProviding?,
        refusal: (_ status: Int, _ body: Data, _ error: RelayError) -> Error? = { _, _, _ in nil }
    ) async throws -> Answer {
        let made = try await makeRequest(call, tokens: tokens)
        let sentID = made.correlation.requestID
        var (data, response) = try await exchange(made.request, call, sentID: sentID)
        if let error = Self.refusal(data, response, sentID: sentID),
           let renewed = try await renewed(made, tokens: tokens, after: error), !call.sendsOnce {
            (data, response) = try await exchange(renewed, call, sentID: sentID)
        }
        if let error = Self.refusal(data, response, sentID: sentID) {
            throw refusal(response.statusCode, data, error) ?? error
        }
        return Answer(data: data, response: response, requestID: RelayError.requestID(of: response, sent: sentID))
    }

    private func exchange(
        _ request: URLRequest, _ call: RelayCall, sentID: String
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request, maxBytes: call.maxResponseBytes)
        } catch {
            throw Self.transportError(error, requestID: sentID)
        }
    }

    private static func refusal(_ data: Data, _ response: HTTPURLResponse, sentID: String) -> RelayError? {
        guard !(200..<300).contains(response.statusCode) else { return nil }
        return RelayError.from(status: response.statusCode, body: data, response: response, sentRequestID: sentID)
    }

    /// The same request with a fresh token, when the server itself refused the one it was sent with.
    /// Nil for every other failure, and for a request that carried none. Not returned to a caller
    /// that went away meanwhile, so nothing is sent for it.
    private func renewed(
        _ made: MadeRequest, tokens: AccessTokenProviding?, after error: RelayError
    ) async throws -> URLRequest? {
        guard case .server(401, _, _, _, _) = error, let tokens, let rejected = made.token else { return nil }
        let fresh = try await tokens.refreshAfterUnauthorized(rejected: rejected)
        try Task.checkCancellation()
        var request = made.request
        request.setValue("Bearer \(fresh)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func decode<Response: Decodable>(_ answer: Answer) throws -> Response {
        if let empty = EmptyAnswer() as? Response { return empty }
        do {
            return try JSONDecoder().decode(Response.self, from: answer.data)
        } catch {
            throw RelayError.decoding(requestID: answer.requestID)
        }
    }

    private struct MadeRequest {
        let request: URLRequest
        let correlation: RequestCorrelation
        /// The access token it carries.
        let token: String?
    }

    private func makeRequest(_ call: RelayCall, tokens: AccessTokenProviding?) async throws -> MadeRequest {
        let url = try call.url(configuration)
        if let key = call.idempotencyKey { try RelayInput.checkIdempotencyKey(key) }
        var request = URLRequest(url: url)
        request.httpMethod = call.method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let timeout = call.timeout { request.timeoutInterval = timeout }
        request.setValue(call.accept, forHTTPHeaderField: "Accept")
        if let body = call.body {
            request.httpBody = body
            request.setValue(call.contentType, forHTTPHeaderField: "Content-Type")
        }
        if let key = call.idempotencyKey { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        let token = try await tokens?.accessToken()
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let correlation = makeCorrelation()
        correlation.apply(to: &request)
        return MadeRequest(request: request, correlation: correlation, token: token)
    }

    private static func transportError(_ error: Error, requestID: String) -> Error {
        if error is RelayError || error is CancellationError { return error }
        if error is ResponseTooLargeError { return RelayError.responseTooLarge(requestID: requestID) }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : RelayError.transport(code: urlError.code.rawValue, requestID: requestID)
        }
        return RelayError.transport(code: URLError.unknown.rawValue, requestID: requestID)
    }
}
