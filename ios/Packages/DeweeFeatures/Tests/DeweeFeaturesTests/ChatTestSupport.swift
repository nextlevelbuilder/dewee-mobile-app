@testable import DeweeFeatures
import DeweeAuth
import DeweeCore
import DeweeNetworking
import DeweeTestSupport
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest

/// Test transport: JSON replies are queued per route, and every chat stream stays open until the
/// test feeds or finishes it, so two chats can be replying at the same time. Records requests and
/// which streams their consumer cancelled. Test-only.
final class ControlledTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var replies: [String: [(Int, Data)]] = [:]
    private var contentTypes: [String: String] = [:]
    private var recorded: [URLRequest] = []
    private var continuations: [AsyncThrowingStream<Data, Error>.Continuation] = []
    private var cancelledStreams: Set<Int> = []
    private var streamFailures: [Error] = []
    private var streamRefusals: [(Int, Data)] = []
    private var heldRoutes: Set<String> = []
    private var heldRequests: [CheckedContinuation<Void, Never>] = []
    /// The cursor each history answer ended at, so asking on from there gets the server's empty page.
    private var historyEnds: Set<String> = []

    /// Queues an answer for the next request whose path ends with `route` (for example `chat/history`).
    func reply(_ route: String, status: Int = 200, fixture: String) throws {
        let data = try ConformanceFixtures.data(fixture)
        lock.withLock { replies[route, default: []].append((status, data)) }
    }

    func reply(_ route: String, status: Int = 200, json: String) {
        lock.withLock { replies[route, default: []].append((status, Data(json.utf8))) }
    }

    func reply(_ route: String, data: Data, contentType: String) {
        lock.withLock {
            replies[route, default: []].append((200, data))
            contentTypes[route] = contentType
        }
    }

    /// Makes the next stream request fail before any response (for example offline).
    func failNextStream(_ error: Error) {
        lock.withLock { streamFailures.append(error) }
    }

    /// Answers the next stream request with an error status instead of a stream.
    func refuseNextStream(status: Int, json: String) {
        lock.withLock { streamRefusals.append((status, Data(json.utf8))) }
    }

    /// Holds every request to `route` until `release()`, to order a late answer after other work.
    func hold(_ route: String) {
        lock.withLock { _ = heldRoutes.insert(route) }
    }

    var heldCount: Int { lock.withLock { heldRequests.count } }

    func release() {
        let waiting: [CheckedContinuation<Void, Never>] = lock.withLock {
            heldRoutes.removeAll()
            defer { heldRequests.removeAll() }
            return heldRequests
        }
        waiting.forEach { $0.resume() }
    }

    var requests: [URLRequest] { lock.withLock { recorded } }
    var openedStreams: Int { lock.withLock { continuations.count } }
    func isCancelled(_ stream: Int) -> Bool { lock.withLock { cancelledStreams.contains(stream) } }

    func requests(to route: String) -> [URLRequest] {
        requests.filter { $0.url?.path.hasSuffix(route) == true }
    }

    /// Feeds raw SSE text to the `index`th opened stream.
    func feed(_ index: Int, _ text: String) {
        let continuation = lock.withLock { continuations[index] }
        continuation.yield(Data(text.utf8))
    }

    func finish(_ index: Int) {
        let continuation = lock.withLock { continuations[index] }
        continuation.finish()
    }

    private static func cursor(of request: URLRequest) -> String? { request.httpBody.flatMap { string("cursor", in: $0) } }

    private static func string(_ key: String, in data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?[key] as? String
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let path = request.url?.path ?? ""
        let held = lock.withLock { heldRoutes.contains { path.hasSuffix($0) } }
        if held {
            await withCheckedContinuation { continuation in
                lock.withLock { heldRequests.append(continuation) }
            }
        }
        let reply: (Int, Data)? = lock.withLock {
            recorded.append(request)
            let path = request.url?.path ?? ""
            let isHistory = path.hasSuffix("chat/history")
            if isHistory, let cursor = Self.cursor(of: request), historyEnds.contains(cursor),
               replies["chat/history"]?.first.map({ $0.0 == 200 && Self.string("cursor", in: $0.1) != cursor }) ?? true {
                return (200, Data(#"{"session_key":"s","cursor":"\#(cursor)","next_cursor":"\#(cursor)","reset":false,"messages":[]}"#.utf8))
            }
            guard let route = replies.keys.filter({ path.hasSuffix($0) }).max(by: { $0.count < $1.count }),
                  var queue = replies[route], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            replies[route] = queue
            if isHistory, let end = Self.string("next_cursor", in: first.1) { historyEnds.insert(end) }
            return first
        }
        guard let reply else { throw URLError(.badServerResponse) }
        let type = lock.withLock { contentTypes.first { path.hasSuffix($0.key) }?.value }
        return (reply.1, HTTPURLResponse(
            url: request.url!, statusCode: reply.0, httpVersion: "HTTP/1.1",
            headerFields: type.map { ["Content-Type": $0] })!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let failure: Error? = lock.withLock {
            recorded.append(request)
            return streamFailures.isEmpty ? nil : streamFailures.removeFirst()
        }
        if let failure { throw failure }
        if let refusal = lock.withLock({ streamRefusals.isEmpty ? nil : streamRefusals.removeFirst() }) {
            let body = AsyncThrowingStream<Data, Error> { $0.yield(refusal.1); $0.finish() }
            return (HTTPURLResponse(url: request.url!, statusCode: refusal.0, httpVersion: "HTTP/1.1", headerFields: nil)!, body)
        }
        var captured: AsyncThrowingStream<Data, Error>.Continuation!
        let stream = AsyncThrowingStream<Data, Error> { captured = $0 }
        let index: Int = lock.withLock {
            continuations.append(captured)
            return continuations.count - 1
        }
        captured.onTermination = { [weak self] termination in
            guard let self, case .cancelled = termination else { return }
            self.lock.withLock { _ = self.cancelledStreams.insert(index) }
        }
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, stream)
    }
}

/// The person's answers, kept in memory. Test-only.
@MainActor
final class ConsentAnswers: ChatAIConsent {
    private var allowed: Set<String>

    init(allowing workspaces: [String] = ["ws_synthetic_0001", "ws_synthetic_0002"]) { allowed = Set(workspaces) }

    func isAllowed(workspaceID: String) -> Bool { allowed.contains(workspaceID) }

    func setAllowed(_ allow: Bool, workspaceID: String) {
        if allow { allowed.insert(workspaceID) } else { allowed.remove(workspaceID) }
    }
}

/// A clock the test moves. Waits end only when the test says so. Test-only.
final class ChatClock: @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_797_000_000)
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var asked: [TimeInterval] = []

    var now: Date { lock.withLock { date } }
    /// Every wait asked for, in order.
    var waits: [TimeInterval] { lock.withLock { asked } }

    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }

    func sleep(_ seconds: TimeInterval) async throws {
        await withCheckedContinuation { continuation in
            lock.withLock {
                asked.append(seconds)
                waiting.append(continuation)
            }
        }
        try Task.checkCancellation()
    }

    /// Ends every wait under way.
    func tick() {
        let ended = lock.withLock {
            defer { waiting = [] }
            return waiting
        }
        ended.forEach { $0.resume() }
    }
}

struct ChatTestTokens: AccessTokenProviding {
    func accessToken() async throws -> String { "dfa_SYNTHETIC_chat" }
    func refreshAfterUnauthorized(rejected: String) async throws -> String { throw AuthError.sessionEnded(requestID: "req-ended") }
}

/// A ready store on a scripted server, for the rules around one chat.
@MainActor
class ChatRuleTestCase: XCTestCase {
    let transport = ControlledTransport()
    let clock = ChatClock()
    let consent = ConsentAnswers()
    let drafts = ChatDraftStore(fileURL: nil)
    let sessionKey = "agent:super-agent:app:direct:usr_synthetic_0001-a1"
    static let empty = #"{"session_key":"s","cursor":"c0","next_cursor":"c0","reset":false,"messages":[]}"#

    func chatStore(
        runStatus: Bool = false, attachments: Bool = false, files: Bool = false, agents: String? = nil,
        ownAttachments: Bool = false, drafts: ChatDraftStore? = nil
    ) async throws -> ChatStore {
        let base = try XCTUnwrap(URL(string: "https://relay.staging.example.invalid/api/client/v1"))
        let client = RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: "dewee-ios"), transport: transport)
        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        transport.reply("/meta", json: """
            {"contract_version":"2026-12-16","sign_in":{"authorize_path":"/a"},"supports":{"session_run_status":\(runStatus),\
            "chat_attachments":\(attachments),"chat_files":\(files)}}
            """)
        if let agents { transport.reply("/agents", json: agents) }
        let asked = transport.requests(to: "/meta").count
        let store = ChatStore(
            context: WorkspaceContext(
                workspaceID: "ws_synthetic_0001", userID: "usr_synthetic_0001", role: .member,
                capabilities: WorkspaceCapabilities(contractVersion: "1", features: ["chat": .init(
                    state: .on, children: ownAttachments ? ["own_attachments": .init(state: .on)] : [:])]),
                relay: client, tokens: ChatTestTokens(), isCurrent: { true }),
            client: client, drafts: drafts ?? self.drafts, consent: consent,
            now: { [clock] in clock.now }, sleep: { [clock] in try await clock.sleep($0) })
        await store.load()
        try await until("the agents answer") { store.agents != .loading }
        try await until("the offers") {
            store.takesAttachments == attachments && store.files.isOffered == files && self.transport.requests(to: "/meta").count == asked + 1
        }
        return store
    }

    /// The listed chat, opened with an empty history.
    func openChat(_ store: ChatStore) async throws -> ChatConversation {
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.empty)
        await chat.open()
        return chat
    }

    @nonobjc func until(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func settle() async throws { try await Task.sleep(nanoseconds: 80_000_000) }

    static func frame(_ event: String, _ json: String) -> String { "event: \(event)\ndata: \(json)\n\n" }

    static func history(_ messages: [(String, String, String)], next: String = "end") -> String {
        let list = messages.map { #"{"id":"\#($0.0)","role":"\#($0.1)","content":"\#($0.2)","created_at":""}"# }.joined(separator: ",")
        return #"{"session_key":"s","cursor":"c0","next_cursor":"\#(next)","reset":false,"messages":[\#(list)]}"#
    }

    func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }
}
