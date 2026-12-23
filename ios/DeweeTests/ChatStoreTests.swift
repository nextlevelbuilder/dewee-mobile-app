@testable import Dewee
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// Test transport: JSON replies are queued per route, and every chat stream stays open until the
/// test feeds or finishes it, so two chats can be replying at the same time. Records requests and
/// which streams their consumer cancelled. Test-only.
final class ControlledTransport: HTTPTransport, @unchecked Sendable {
    // @unchecked: all mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var replies: [String: [(Int, Data)]] = [:]
    private var recorded: [URLRequest] = []
    private var continuations: [AsyncThrowingStream<Data, Error>.Continuation] = []
    private var cancelledStreams: Set<Int> = []
    private var streamFailures: [Error] = []
    private var heldRoutes: Set<String> = []
    private var heldRequests: [CheckedContinuation<Void, Never>] = []

    /// Queues an answer for the next request whose path ends with `route` (for example `chat/history`).
    func reply(_ route: String, status: Int = 200, fixture: String) throws {
        let data = try ConformanceFixtures.data(fixture)
        lock.withLock { replies[route, default: []].append((status, data)) }
    }

    func reply(_ route: String, status: Int = 200, json: String) {
        lock.withLock { replies[route, default: []].append((status, Data(json.utf8))) }
    }

    /// Makes the next stream request fail before any response (for example offline).
    func failNextStream(_ error: Error) {
        lock.withLock { streamFailures.append(error) }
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
            guard let route = replies.keys.filter({ path.hasSuffix($0) }).max(by: { $0.count < $1.count }),
                  var queue = replies[route], !queue.isEmpty else { return nil }
            let first = queue.removeFirst()
            replies[route] = queue
            return first
        }
        guard let reply else { throw URLError(.badServerResponse) }
        return (reply.1, HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let failure: Error? = lock.withLock {
            recorded.append(request)
            return streamFailures.isEmpty ? nil : streamFailures.removeFirst()
        }
        if let failure { throw failure }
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

@MainActor
final class ChatStoreTests: XCTestCase {
    private let base = URL(string: "https://relay.staging.example.invalid/api/client/v1")!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "chat-store-tests-\(UUID().uuidString)")
    }

    /// The person already agreed to AI processing in both synthetic workspaces, unless a test says otherwise.
    private func consent(allowing workspaces: [String] = ["ws_synthetic_0001", "ws_synthetic_0002"]) -> AIConsentStore {
        let consent = AIConsentStore(server: "relay.staging.example.invalid", defaults: defaults)
        workspaces.forEach { consent.setAllowed(true, workspaceID: $0) }
        return consent
    }

    private func store(
        _ transport: ControlledTransport, drafts: ChatDraftStore = ChatDraftStore(fileURL: nil), consent: AIConsentStore? = nil,
        chat: CapabilityState? = .on
    ) throws -> ChatStore {
        let client = RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: "dewee-ios"), transport: transport)
        return ChatStore(
            context: context(client, role: .owner, chat: chat), client: client, drafts: drafts, consent: consent ?? self.consent())
    }

    private func context(_ client: RelayClient, role: WorkspaceRole, chat: CapabilityState?) -> WorkspaceContext {
        WorkspaceContext(
            workspaceID: "ws_synthetic_0001", userID: "usr_synthetic_0001", role: role,
            capabilities: WorkspaceCapabilities(
                contractVersion: "2026-12-15", features: chat.map { ["chat": .init(state: $0)] } ?? [:]),
            relay: client, tokens: StaticTokens(), isCurrent: { true })
    }

    private func readyStore(
        _ transport: ControlledTransport, drafts: ChatDraftStore = ChatDraftStore(fileURL: nil), consent: AIConsentStore? = nil
    ) async throws -> ChatStore {
        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        let store = try store(transport, drafts: drafts, consent: consent)
        await store.load()
        XCTAssertEqual(store.access, .ready)
        return store
    }

    /// Waits for main-actor work started by the code under test.
    private func eventually(_ what: String, timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private static func frame(_ event: String, _ json: String) -> String { "event: \(event)\ndata: \(json)\n\n" }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    // MARK: Gating and states

    func testLoadsOwnChatsOfTheOpenWorkspace() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        XCTAssertEqual(store.sessions.count, 2)
        let sessionsCall = try XCTUnwrap(transport.requests(to: "/sessions").first)
        XCTAssertTrue(sessionsCall.url?.path.contains("ws_synthetic_0001") == true)
        XCTAssertTrue(sessionsCall.url?.query?.contains("limit=50") == true)
    }

    func testChatClosedUnlessCapabilityIsExactlyOn() async throws {
        let cases: [(CapabilityState?, CapabilityState)] = [
            (.off, .off), (.forbidden, .forbidden), (.scopeRequired, .scopeRequired), (nil, .unsupported),
            (.unknown("later"), .unknown("later")),
        ]
        for (reported, expected) in cases {
            let transport = ControlledTransport()
            let store = try store(transport, chat: reported)
            await store.load()
            XCTAssertEqual(store.access, .unavailable(expected))
            XCTAssertTrue(transport.requests(to: "/sessions").isEmpty, "no chat call while chat is not on")
            XCTAssertNil(store.newConversation())
        }
    }

    func testFailedAndRevokedAreDistinct() async throws {
        let unanswered = ControlledTransport() // no reply queued: the transport fails without an answer
        let unansweredStore = try store(unanswered)
        await unansweredStore.load()
        guard case .failed(_, let failedID) = unansweredStore.access else { return XCTFail("got \(unansweredStore.access)") }
        XCTAssertNotNil(failedID)

        let revoked = ControlledTransport()
        revoked.reply("/sessions", status: 403, json: #"{"error":{"code":"forbidden","message":"Synthetic: no access."}}"#)
        let revokedStore = try store(revoked)
        await revokedStore.load()
        guard case .revoked(let id) = revokedStore.access else { return XCTFail("got \(revokedStore.access)") }
        XCTAssertNotNil(id, "the request id stays copyable")
    }

    func testARoleChangeKeepsChatsAndClosedChatDoesNot() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let open = store.conversation(for: store.sessions[0])
        let client = RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: "dewee-ios"), transport: transport)
        XCTAssertTrue(store.adopt(context(client, role: .member, chat: .on)))
        XCTAssertTrue(store.conversation(for: store.sessions[0]) === open)
        XCTAssertFalse(store.adopt(context(client, role: .member, chat: .off)))
        store.close()
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertNil(store.conversation(id: open.id))
    }

    func testANewChatWithAnAgentIsItsOwnAndKeepsItsAgent() async throws {
        let transport = ControlledTransport()
        let drafts = ChatDraftStore(fileURL: nil)
        let store = try await readyStore(transport, drafts: drafts)
        let plain = try XCTUnwrap(store.newConversation())
        let helper = try XCTUnwrap(store.newConversation(agentKey: "helper"))
        XCTAssertTrue(plain !== helper)
        XCTAssertTrue(store.newConversation(agentKey: "helper") === helper)
        XCTAssertNil(store.newConversation(agentKey: "Not a key"))
        helper.draft = "for the helper"

        let relaunched = try await readyStore(transport, drafts: drafts)
        XCTAssertEqual(relaunched.newConversation()?.draft, "", "the plain new chat never takes another agent's draft")
        let kept = try XCTUnwrap(relaunched.newConversation(agentKey: "helper"))
        XCTAssertEqual(kept.draft, "for the helper")
        kept.send()
        try await eventually("the stream") { transport.openedStreams == 1 }
        let sent = try body(try XCTUnwrap(transport.requests(to: "/chat/stream").first))
        XCTAssertEqual(sent["agent_key"] as? String, "helper")
        XCTAssertNil(sent["session_key"])
        kept.shutdown()
    }

    func testAChatCanBeOpenedByItsKeyAlone() async throws {
        let store = try await readyStore(ControlledTransport())
        let listed = store.conversation(for: store.sessions[0])
        XCTAssertTrue(store.conversation(sessionKey: store.sessions[0].key) === listed)
        XCTAssertEqual(store.conversation(sessionKey: "agent:helper:app:direct:older").sessionKey, "agent:helper:app:direct:older")
    }

    func testOfflineIsReportedWithRequestID() {
        let access = ChatStore.access(for: RelayError.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "req-offline"))
        XCTAssertEqual(access, .offline(requestID: "req-offline"))
    }

    // MARK: Independent sessions

    func testOpeningBWhileARunsKeepsDraftsProgressAndStopSeparate() async throws {
        let transport = ControlledTransport()
        let drafts = ChatDraftStore(fileURL: nil)
        let store = try await readyStore(transport, drafts: drafts)
        let a = store.conversation(for: store.sessions[0])
        let b = store.conversation(for: store.sessions[1])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await a.loadHistory()
        await b.loadHistory()
        XCTAssertTrue(a !== b)

        a.draft = "Question for A"
        b.draft = "Câu hỏi cho B"
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: a.sessionKey!)), "Question for A")
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: b.sessionKey!)), "Câu hỏi cho B")

        a.send()
        try await eventually("A's stream") { transport.openedStreams == 1 }
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_a","session_key":"\#(a.sessionKey!)","agent_key":"super-agent"}"#))
        transport.feed(0, Self.frame("message.delta", #"{"delta":"Working on A"}"#))
        try await eventually("A's first delta") { a.transcript.messages.last?.content == "Working on A" }

        b.send()
        try await eventually("B's stream") { transport.openedStreams == 2 }
        transport.feed(1, Self.frame("chat.started", #"{"run_id":"run_b","session_key":"\#(b.sessionKey!)","agent_key":"super-agent"}"#))
        transport.feed(1, Self.frame("message.delta", #"{"delta":"B partial"}"#))
        try await eventually("B's first delta") { b.transcript.messages.last?.content == "B partial" }
        XCTAssertEqual(a.phase, .streaming)
        XCTAssertEqual(b.phase, .streaming)
        XCTAssertTrue(store.isRunning(sessionKey: a.sessionKey!))
        XCTAssertTrue(store.isRunning(sessionKey: b.sessionKey!))

        try transport.reply("chat/abort", fixture: "fixtures/http/chat-abort-ok.json")
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        b.stop()
        try await eventually("B stopped") { b.phase == .idle }
        try await eventually("B's stream closed") { transport.isCancelled(1) }
        XCTAssertFalse(transport.isCancelled(0), "A's stream is untouched")
        let abort = try body(XCTUnwrap(transport.requests(to: "chat/abort").first))
        XCTAssertEqual(abort["session_key"] as? String, b.sessionKey)
        XCTAssertEqual(abort["run_id"] as? String, "run_b")
        XCTAssertEqual(transport.requests(to: "chat/abort").count, 1)
        XCTAssertEqual(b.transcript.messages.last?.delivery, .stopped)
        XCTAssertEqual(a.phase, .streaming, "stopping B does not affect A")

        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"2","reset":false,"messages":[{"id":"m0","role":"user","content":"Question for A","created_at":""},{"id":"m1","role":"assistant","content":"Done with A.","created_at":""}]}"#)
        transport.feed(0, Self.frame("message.completed", #"{"message":{"role":"assistant","content":"Done with A.","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await eventually("A finished and reconciled") { a.phase == .idle && a.transcript.messages.last?.id == "m1" }
        XCTAssertEqual(a.transcript.messages.map(\.content), ["Question for A", "Done with A."])
        XCTAssertNil(a.failure)
        XCTAssertEqual(a.draft, "")
        XCTAssertEqual(b.draft, "", "B's sent draft is cleared; A's completion never touched it")
    }

    func testNewChatAdoptsSessionKeyAndMovesItsDraft() async throws {
        let transport = ControlledTransport()
        let drafts = ChatDraftStore(fileURL: nil)
        let store = try await readyStore(transport, drafts: drafts)
        let chat = try XCTUnwrap(store.newConversation())
        XCTAssertTrue(store.newConversation() === chat, "the one unsent new chat is reused")
        chat.draft = "Lập kế hoạch tuần"
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: chat.id)), "Lập kế hoạch tuần")

        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        let sent = try body(XCTUnwrap(transport.requests(to: "chat/stream").first))
        XCTAssertNil(sent["session_key"], "a new chat sends no session_key")
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"agent:super-agent:app:direct:usr_synthetic_0001-n1","agent_key":"super-agent"}"#))
        try await eventually("session key") { chat.sessionKey != nil }
        XCTAssertEqual(chat.sessionKey, "agent:super-agent:app:direct:usr_synthetic_0001-n1")
        XCTAssertFalse(store.newConversation() === chat, "a started chat is no longer the unsent new chat")

        chat.draft = "follow-up"
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: chat.sessionKey!)), "follow-up")
        chat.shutdown()
    }

    // MARK: Retry

    func testAcceptedTurnErrorReconcilesThroughHistoryWithCopyableRequestID() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory() // the history before this turn is known
        chat.draft = "Tóm tắt doanh thu tuần này"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.feed(0, String(decoding: try ConformanceFixtures.data("fixtures/sse/stream-error-ok.sse"), as: UTF8.self))
        try await eventually("failure") { chat.failure != nil }

        let failure = try XCTUnwrap(chat.failure)
        XCTAssertEqual(failure.kind, .unknownOutcome)
        XCTAssertEqual(failure.recovery, .reconcile("Tóm tắt doanh thu tuần này"), "an accepted turn is never resent blindly")
        let sentID = transport.requests(to: "chat/stream").first?.value(forHTTPHeaderField: "X-Request-Id")
        XCTAssertEqual(failure.requestID, sentID)
        XCTAssertNotNil(failure.requestID)

        try transport.reply("chat/history", fixture: "fixtures/http/chat-history-ok.json")
        chat.retry()
        try await eventually("reconciled") { chat.phase == .idle && chat.transcript.messages.first?.id == "m0" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(transport.openedStreams, 1, "nothing was resent")
        XCTAssertEqual(chat.draft, "", "the turn landed, so the text is not handed back")
    }

    func testTurnThatNeverLandedGoesBackToTheComposer() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        chat.draft = "Lost question"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0) // closes without a terminal frame
        try await eventually("failure") { chat.failure != nil }
        XCTAssertEqual(chat.failure?.kind, .unknownOutcome)

        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        chat.retry()
        try await eventually("reconciled") { chat.phase == .idle && chat.failure == nil && chat.draft == "Lost question" }
        XCTAssertTrue(chat.transcript.messages.isEmpty)
    }

    func testRejectedTurnIsResentOnRetry() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        transport.failNextStream(RelayError.server(status: 429, code: "rate_limited", message: "", retryAfterSeconds: 30, requestID: "req-429"))
        chat.draft = "Again"
        chat.send()
        try await eventually("failure") { chat.failure != nil }
        XCTAssertEqual(chat.failure, ChatFailure(kind: .rateLimited, recovery: .resend("Again"), requestID: "req-429"))

        chat.retry()
        try await eventually("resent") { transport.openedStreams == 1 }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.transcript.messages.filter { $0.role == .user }.map(\.content), ["Again"], "the failed copy is replaced, not duplicated")
        chat.shutdown()
    }

    func testStoppedFrameMeansAccessChanged() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        chat.draft = "Hi"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.feed(0, String(decoding: try ConformanceFixtures.data("fixtures/sse/stream-stopped-ok.sse"), as: UTF8.self))
        try await eventually("failure") { chat.failure != nil }
        XCTAssertEqual(chat.failure?.kind, .accessEnded)
        XCTAssertFalse(chat.failure?.canRetry ?? true)
    }

    // MARK: History

    func testOpeningAChatReadsItsHistory() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"200","reset":false,"messages":[{"id":"m0","role":"user","content":"First page","created_at":""}]}"#)
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"200","next_cursor":"202","reset":false,"messages":[{"id":"m201","role":"assistant","content":"Last reply","created_at":""}]}"#)
        await chat.loadHistory()
        XCTAssertTrue(chat.historyLoaded)
        XCTAssertEqual(chat.transcript.messages.map(\.id), ["m0", "m201"])
        let calls = transport.requests(to: "chat/history")
        XCTAssertEqual(calls.count, 2, "a full page is followed; a short page is the end")
        XCTAssertNil(try body(calls[0])["cursor"])
        XCTAssertEqual(try body(calls[1])["cursor"] as? String, "200")
        XCTAssertEqual(try body(calls[0])["limit"] as? Int, 200)
    }

    func testHistoryFailureOffersReload() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        await chat.loadHistory()
        XCTAssertEqual(chat.failure?.kind, .historyUnavailable)
        XCTAssertEqual(chat.failure?.recovery, .reloadHistory)
        XCTAssertNotNil(chat.failure?.requestID)
    }

    // MARK: Turn ownership

    func testFinishedTurnNeverEndsOrTrimsTheNextTurn() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()

        chat.draft = "First"
        chat.send()
        try await eventually("first stream") { transport.openedStreams == 1 }
        // The read-back after the first reply is held until the second turn has started.
        transport.hold("chat/history")
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"2","reset":false,"messages":[{"id":"m0","role":"user","content":"First","created_at":""},{"id":"m1","role":"assistant","content":"One.","created_at":""}]}"#)
        transport.feed(0, Self.frame("message.completed", #"{"message":{"role":"assistant","content":"One.","created_at":"2026-12-15T00:00:00Z"}}"#))
        try await eventually("first reply done") { chat.phase == .idle && transport.heldCount == 1 }

        chat.draft = "Second"
        chat.send()
        try await eventually("second stream") { transport.openedStreams == 2 }
        // The first stream now ends and its late read-back arrives: neither may touch turn two.
        transport.finish(0)
        transport.release()
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(chat.phase, .streaming, "the second turn is still running")
        XCTAssertNil(chat.failure, "the first turn's end is not reported against the second")
        XCTAssertFalse(transport.isCancelled(1))
        let second = try XCTUnwrap(chat.transcript.messages.last { $0.role == .user })
        XCTAssertEqual(second.content, "Second")
        XCTAssertEqual(second.delivery, .sent, "the new message stays on screen, not trimmed or marked unconfirmed")
        XCTAssertEqual(chat.transcript.messages.last?.delivery, .streaming)

        // Turn two now drops without a terminal frame. History holds only turn one, which must
        // not be read as turn two landing: the text comes back to the composer.
        transport.finish(1)
        try await eventually("second turn unknown") { chat.failure?.kind == .unknownOutcome }
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"2","reset":false,"messages":[{"id":"m0","role":"user","content":"First","created_at":""},{"id":"m1","role":"assistant","content":"One.","created_at":""}]}"#)
        chat.retry()
        try await eventually("text handed back") { chat.phase == .idle && chat.draft == "Second" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["First", "One."])
    }

    func testSendingWaitsForHistory() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        await chat.loadHistory()
        chat.draft = "Not yet"
        XCTAssertFalse(chat.canSend, "without history a dropped turn could not be decided")
        chat.send()
        XCTAssertEqual(transport.openedStreams, 0)
        XCTAssertEqual(chat.draft, "Not yet")
    }

    func testIdenticalEarlierMessageIsNotTakenForTheDroppedTurn() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"1","reset":false,"messages":[{"id":"m0","role":"user","content":"ok","created_at":""}]}"#)
        await chat.loadHistory()
        chat.draft = "ok"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0)
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }

        // History still holds only the earlier "ok": this turn did not land.
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"1","reset":false,"messages":[{"id":"m0","role":"user","content":"ok","created_at":""}]}"#)
        chat.retry()
        try await eventually("handed back") { chat.phase == .idle && chat.draft == "ok" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.transcript.messages.map(\.content), ["ok"])
    }

    func testLandedTurnStaysOutOfTheComposer() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"1","reset":false,"messages":[{"id":"m0","role":"user","content":"ok","created_at":""}]}"#)
        await chat.loadHistory()
        chat.draft = "ok"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0)
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }

        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"3","reset":false,"messages":[{"id":"m0","role":"user","content":"ok","created_at":""},{"id":"m1","role":"user","content":"ok","created_at":""},{"id":"m2","role":"assistant","content":"Noted.","created_at":""}]}"#)
        chat.retry()
        try await eventually("reconciled") { chat.phase == .idle && chat.transcript.messages.count == 3 }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.draft, "", "one tap must not send the landed turn again")
    }

    func testFailedReloadKeepsTheDecisionPendingUntilAReadSucceeds() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        chat.draft = "Lost unless kept"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0)
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }

        transport.reply("chat/history", status: 503, json: #"{"error":{"code":"runtime_unavailable","message":"Synthetic."}}"#)
        chat.retry()
        try await eventually("still pending") { chat.phase == .idle && chat.failure != nil }
        XCTAssertEqual(chat.failure?.kind, .unknownOutcome)
        XCTAssertEqual(chat.failure?.recovery, .reconcile("Lost unless kept"))
        XCTAssertEqual(chat.draft, "")

        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        chat.retry()
        try await eventually("decided") { chat.phase == .idle && chat.draft == "Lost unless kept" }
        XCTAssertNil(chat.failure)
        XCTAssertTrue(chat.transcript.messages.isEmpty)
        XCTAssertEqual(transport.openedStreams, 1, "nothing was resent")
    }

    /// An empty history page (the end of the chat).
    private static let emptyHistory = #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#

    /// Sends `text` and closes the stream without a terminal frame, so its outcome is unknown.
    private func dropTurn(_ text: String, chat: ChatConversation, transport: ControlledTransport) async throws {
        chat.draft = text
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0)
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }
    }

    func testReconcileWaitsForAHistoryReadAlreadyUnderWay() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.emptyHistory)
        await chat.loadHistory()
        try await dropTurn("Landed while reading", chat: chat, transport: transport)

        // A read starts (the screen reappears) and is held before the turn shows in history.
        transport.hold("chat/history")
        transport.reply("chat/history", json: Self.emptyHistory)
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"2","reset":false,"messages":[{"id":"m0","role":"user","content":"Landed while reading","created_at":""},{"id":"m1","role":"assistant","content":"Done.","created_at":""}]}"#)
        let screenRead = Task { await chat.loadHistory() }
        try await eventually("read under way") { transport.heldCount == 1 && chat.phase == .loadingHistory }

        chat.retry() // reconcile is asked for while that read is in flight
        XCTAssertNil(chat.failure, "the retry is taken, not dropped")
        try await eventually("reconcile waits on that read") { chat.historyReadJoiners == 1 }
        XCTAssertEqual(transport.requests(to: "chat/history").count, 1, "no second read while the first is held")
        transport.release()
        _ = await screenRead.value
        try await eventually("decided on a fresh read") {
            transport.requests(to: "chat/history").count == 3 && chat.phase == .idle && chat.transcript.messages.count == 2
        }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.draft, "", "the stale read must not hand back a turn that landed")
        XCTAssertEqual(chat.transcript.messages.map(\.id), ["m0", "m1"])
        XCTAssertEqual(transport.openedStreams, 1, "nothing was resent")
    }

    func testConcurrentHistoryLoadsShareOneRead() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.hold("chat/history")
        transport.reply("chat/history", json: Self.emptyHistory)
        let first = Task { await chat.loadHistory() }
        try await eventually("read under way") { transport.heldCount == 1 }
        let second = Task { await chat.loadHistory() }
        try await eventually("the second caller joins the read") { chat.historyReadJoiners == 1 }
        transport.release()
        let results = [await first.value, await second.value]
        XCTAssertEqual(results, [true, true], "the joined caller learns the read succeeded")
        XCTAssertEqual(transport.requests(to: "chat/history").count, 1)
    }

    func testSendDuringReconcileKeepsTheLiveTurnFree() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.emptyHistory)
        await chat.loadHistory()
        try await dropTurn("First try", chat: chat, transport: transport)

        chat.retry() // reconcile is asked for, and before it runs the person sends again
        chat.draft = "Next question"
        chat.send()
        XCTAssertEqual(chat.phase, .streaming)
        try await eventually("new stream") { transport.openedStreams == 2 }
        try await eventually("superseded reconcile ended") { chat.reconcilesFinished == 1 }
        XCTAssertNil(chat.failure, "the superseded decision must not fail the live turn")
        XCTAssertEqual(chat.phase, .streaming)
        XCTAssertEqual(chat.draft, "", "nothing is handed back into the composer")
        XCTAssertEqual(transport.requests(to: "chat/history").count, 1, "the superseded decision reads nothing")
        chat.shutdown()
    }

    func testSendDuringReconcileOfAnUnnamedNewChatKeepsTheLiveTurnFree() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = try XCTUnwrap(store.newConversation())
        chat.draft = "First try"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0) // closes before chat.started, so the chat never learns its key
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }
        XCTAssertNil(chat.sessionKey)

        chat.retry() // reconcile is asked for, and before it runs the person sends again
        chat.draft = "Next question"
        chat.send()
        XCTAssertEqual(chat.phase, .streaming)
        try await eventually("superseded reconcile ended") { chat.reconcilesFinished == 1 }
        XCTAssertNil(chat.failure, "a stale decision must not send the live turn to the chat list")
        XCTAssertEqual(chat.phase, .streaming)
        XCTAssertEqual(transport.openedStreams, 2)
        chat.shutdown()
    }

    /// Opens a stream that fails with `error` before any stream handle exists.
    private func failedOpen(_ error: Error, text: String) async throws -> ChatConversation {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: Self.emptyHistory)
        await chat.loadHistory()
        transport.failNextStream(error)
        chat.draft = text
        chat.send()
        try await eventually("failure") { chat.failure != nil }
        return chat
    }

    func testTransportFailureThatMayHaveReachedTheGatewayIsReconciled() async throws {
        for code in [URLError.timedOut, .networkConnectionLost, .badServerResponse] {
            let chat = try await failedOpen(URLError(code), text: "Maybe sent")
            XCTAssertEqual(chat.failure?.kind, .unknownOutcome, "\(code)")
            XCTAssertEqual(chat.failure?.recovery, .reconcile("Maybe sent"), "\(code) may have landed: never resent")
            XCTAssertNotNil(chat.failure?.requestID)
        }
    }

    func testTransportFailureBeforeTheRequestLeftIsResent() async throws {
        for code in [URLError.cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .secureConnectionFailed,
                     .serverCertificateUntrusted, .notConnectedToInternet] {
            let chat = try await failedOpen(URLError(code), text: "Never sent")
            XCTAssertEqual(chat.failure?.recovery, .resend("Never sent"), "\(code) never left the device")
            XCTAssertNotEqual(chat.failure?.kind, .unknownOutcome, "\(code)")
        }
    }

    func testGatewayErrorOnStreamOpenIsReconciled() async throws {
        let errors: [RelayError] = [
            .server(status: 502, code: "bad_gateway", message: "", retryAfterSeconds: nil, requestID: "req-502"),
            .server(status: 503, code: "runtime_unavailable", message: "", retryAfterSeconds: nil, requestID: "req-503"),
            .unexpectedStatus(status: 504, requestID: "req-504"),
        ]
        for error in errors {
            let chat = try await failedOpen(error, text: "Proxy answered")
            XCTAssertEqual(
                chat.failure, ChatFailure(kind: .unknownOutcome, recovery: .reconcile("Proxy answered"), requestID: error.requestID),
                "a proxy may answer after the Gateway accepted the turn"
            )
        }
    }

    func testOtherRejectionsOnStreamOpenAreStillResent() async throws {
        let errors: [RelayError] = [
            .server(status: 400, code: "invalid_request", message: "", retryAfterSeconds: nil, requestID: "req-400"),
            .server(status: 500, code: "internal", message: "", retryAfterSeconds: nil, requestID: "req-500"),
            .unexpectedStatus(status: 409, requestID: "req-409"),
        ]
        for error in errors {
            let chat = try await failedOpen(error, text: "Rejected")
            XCTAssertEqual(chat.failure, ChatFailure(kind: .replyFailed, recovery: .resend("Rejected"), requestID: error.requestID))
        }
        let limited = try await failedOpen(
            RelayError.server(status: 429, code: "rate_limited", message: "", retryAfterSeconds: 30, requestID: "req-429"), text: "Later"
        )
        XCTAssertEqual(limited.failure, ChatFailure(kind: .rateLimited, recovery: .resend("Later"), requestID: "req-429"))
    }

    func testMessageFromAnotherDeviceIsNotTakenForTheDroppedTurn() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"1","reset":false,"messages":[{"id":"m0","role":"user","content":"Earlier","created_at":""}]}"#)
        await chat.loadHistory()
        try await dropTurn("Sent from the phone", chat: chat, transport: transport)

        // Meanwhile the person wrote from another device; this turn never landed.
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"3","reset":false,"messages":[{"id":"m0","role":"user","content":"Earlier","created_at":""},{"id":"m1","role":"user","content":"Sent from the iPad","created_at":""},{"id":"m2","role":"assistant","content":"Got it.","created_at":""}]}"#)
        chat.retry()
        try await eventually("handed back") { chat.phase == .idle && chat.draft == "Sent from the phone" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(transport.openedStreams, 1, "the text is handed back, never resent")
    }

    /// One history page of `count` user messages starting at stored index `from`.
    private static func page(from: Int, count: Int, next: Int) -> String {
        let messages = (from..<(from + count)).map { #"{"id":"m\#($0)","role":"user","content":"Old \#($0)","created_at":""}"# }
        let body = messages.joined(separator: ",")
        return #"{"session_key":"s","cursor":"\#(from)","next_cursor":"\#(next)","reset":false,"messages":[\#(body)]}"#
    }

    func testTurnPastTheHistoryReadCapIsHandedBackNotResent() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        let limit = ChatConversation.historyPageLimit
        let pages = ChatConversation.maximumHistoryPages
        for index in 0..<pages {
            transport.reply("chat/history", json: Self.page(from: index * limit, count: limit, next: (index + 1) * limit))
        }
        await chat.loadHistory()
        XCTAssertEqual(chat.transcript.messages.count, limit * pages)
        try await dropTurn("Beyond the cap", chat: chat, transport: transport)

        // The turn did land, as message 4001, past what one read goes through.
        for index in 0..<pages {
            transport.reply("chat/history", json: Self.page(from: index * limit, count: limit, next: (index + 1) * limit))
        }
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"4000","next_cursor":"4001","reset":false,"messages":[{"id":"m4000","role":"user","content":"Beyond the cap","created_at":""}]}"#)
        chat.retry()
        try await eventually("handed back") {
            transport.requests(to: "chat/history").count == pages * 2 && chat.phase == .idle && chat.draft == "Beyond the cap"
        }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(transport.openedStreams, 1, "the person decides; nothing is resent automatically")
    }

    func testTurnAfterHistoryResetIsHandedBackNotResent() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"3","reset":false,"messages":[{"id":"m0","role":"user","content":"One","created_at":""},{"id":"m1","role":"user","content":"Two","created_at":""},{"id":"m2","role":"user","content":"Three","created_at":""}]}"#)
        await chat.loadHistory()
        try await dropTurn("After compaction", chat: chat, transport: transport)

        // The Gateway compacted the chat: history restarts shorter, with the turn inside it.
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"2","reset":true,"messages":[{"id":"c0","role":"assistant","content":"Summary so far.","created_at":""},{"id":"c1","role":"user","content":"After compaction","created_at":""}]}"#)
        chat.retry()
        try await eventually("handed back") { chat.phase == .idle && chat.draft == "After compaction" }
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.transcript.messages.map(\.id), ["c0", "c1"], "history shows the reset chat, so the person sees what landed")
        XCTAssertEqual(transport.openedStreams, 1, "the text is handed back, never resent")
    }

    func testNewChatWithoutSessionKeyIsNeverResentBlindly() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = try XCTUnwrap(store.newConversation())
        chat.draft = "Start the weekly report"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        transport.finish(0) // accepted, but closed before `chat.started`
        try await eventually("failure") { chat.failure?.kind == .unknownOutcome }

        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        chat.retry()
        let sentID = transport.requests(to: "chat/stream").first?.value(forHTTPHeaderField: "X-Request-Id")
        try await eventually("check chats") { chat.failure?.kind == .checkChats }
        XCTAssertFalse(chat.failure?.canRetry ?? true)
        XCTAssertEqual(chat.failure?.requestID, sentID, "the request id stays copyable")
        XCTAssertNotNil(sentID)
        XCTAssertEqual(chat.draft, "", "the text is not offered for a second send")
        XCTAssertEqual(chat.transcript.messages.first?.delivery, .notConfirmed)
        XCTAssertEqual(transport.openedStreams, 1)
    }

    func testPendingNewChatDraftStaysInItsOwnSlotUntilNamed() async throws {
        let transport = ControlledTransport()
        let drafts = ChatDraftStore(fileURL: nil)
        let store = try await readyStore(transport, drafts: drafts)
        let chat = try XCTUnwrap(store.newConversation())
        let ownSlot = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: chat.id)
        chat.draft = "Hello"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        chat.draft = "Typed before the chat was named"
        XCTAssertEqual(drafts.draft(for: ownSlot), "Typed before the chat was named", "a relaunch finds it")

        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"agent:super-agent:app:direct:usr_synthetic_0001-n1","agent_key":"super-agent"}"#))
        try await eventually("session key") { chat.sessionKey != nil }
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: chat.sessionKey!)), "Typed before the chat was named")
        XCTAssertEqual(drafts.draft(for: ownSlot), "", "the slot moved with the chat")
        chat.shutdown()
    }

    func testTwoPendingNewChatsKeepSeparateDrafts() async throws {
        let transport = ControlledTransport()
        let drafts = ChatDraftStore(fileURL: nil)
        let store = try await readyStore(transport, drafts: drafts)
        let first = try XCTUnwrap(store.newConversation())
        first.draft = "First question"
        first.send()
        try await eventually("first stream") { transport.openedStreams == 1 }
        first.draft = "Follow-up for the first chat"

        // The first chat is still waiting for its session key when a second new chat opens.
        let second = try XCTUnwrap(store.newConversation())
        XCTAssertFalse(second === first, "a chat already sending is not the unsent new chat")
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(second.draft, "", "the second chat does not inherit the first chat's draft")
        second.draft = "Second question"

        XCTAssertEqual(first.draft, "Follow-up for the first chat")
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: first.id)), "Follow-up for the first chat")
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: second.id)), "Second question")

        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"agent:super-agent:app:direct:usr_synthetic_0001-n1","agent_key":"super-agent"}"#))
        try await eventually("first named") { first.sessionKey != nil }
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: first.sessionKey!)), "Follow-up for the first chat")
        XCTAssertEqual(second.draft, "Second question", "naming the first chat leaves the second chat's draft alone")
        XCTAssertEqual(drafts.draft(for: ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: second.id)), "Second question")
        first.shutdown()
    }

    func testPendingNewChatDraftsSurviveRelaunch() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-drafts-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("drafts.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let transport = ControlledTransport()
        let store = try await readyStore(transport, drafts: ChatDraftStore(fileURL: file))
        let first = try XCTUnwrap(store.newConversation())
        first.draft = "First question"
        first.send()
        try await eventually("first stream") { transport.openedStreams == 1 }
        first.draft = "Kept for the first chat"
        let second = try XCTUnwrap(store.newConversation())
        second.draft = "Kept for the second chat"
        store.close() // the app ends before either chat was named

        // Relaunch: a fresh store reads the same file.
        let relaunchedTransport = ControlledTransport()
        let relaunched = try await readyStore(relaunchedTransport, drafts: ChatDraftStore(fileURL: file))
        let restoredA = try XCTUnwrap(relaunched.newConversation())
        let restoredB = try XCTUnwrap(relaunched.newConversation())
        XCTAssertFalse(restoredA === restoredB, "each kept draft comes back, none is hidden behind another")
        XCTAssertEqual(
            Set([restoredA.id, restoredB.id]), Set([first.id, second.id]),
            "each new chat comes back under its own id"
        )
        let kept = [first.id: "Kept for the first chat", second.id: "Kept for the second chat"]
        XCTAssertEqual(restoredA.draft, kept[restoredA.id])
        XCTAssertEqual(restoredB.draft, kept[restoredB.id])
        let third = try XCTUnwrap(relaunched.newConversation())
        XCTAssertTrue(third === restoredA || third === restoredB, "with nothing else kept, an unsent new chat is reused")
    }

    func testLegacySharedNewChatDraftIsStillOffered() async throws {
        let drafts = ChatDraftStore(fileURL: nil)
        let legacy = ChatDraftStore.key(workspaceID: "ws_synthetic_0001", chat: ChatConversation.legacyNewChatDraftName)
        drafts.setDraft("Typed in an earlier build", for: legacy)
        let store = try await readyStore(ControlledTransport(), drafts: drafts)
        let chat = try XCTUnwrap(store.newConversation())
        XCTAssertEqual(chat.draft, "Typed in an earlier build")
    }

    func testListRefreshUpdatesTheTitleOfAChatStartedHere() async throws {
        let transport = ControlledTransport()
        let store = try await readyStore(transport)
        let chat = try XCTUnwrap(store.newConversation())
        chat.draft = "Báo cáo"
        chat.send()
        try await eventually("stream") { transport.openedStreams == 1 }
        try transport.reply("/sessions", fixture: "fixtures/http/sessions-ok.json")
        transport.feed(0, Self.frame("chat.started", #"{"run_id":"run_n","session_key":"agent:super-agent:app:direct:usr_synthetic_0001-a1","agent_key":"super-agent"}"#))
        try await eventually("title from the list") { chat.title == "Báo cáo doanh thu tuần" }
        XCTAssertTrue(chat.id.hasPrefix("new-"), "the chat keeps its local id")
        chat.shutdown()
    }

    // MARK: AI consent

    func testNothingIsSentUntilThePersonAllowsAI() async throws {
        let transport = ControlledTransport()
        let consent = self.consent(allowing: [])
        let store = try await readyStore(transport, consent: consent)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        chat.draft = "Danh sách khách hàng tuần này"
        XCTAssertTrue(chat.needsAIConsent)
        XCTAssertTrue(chat.canSend, "the send button stays usable; tapping it asks first")

        chat.send() // declined or not yet asked: nothing leaves the device
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(transport.openedStreams, 0)
        XCTAssertEqual(chat.draft, "Danh sách khách hàng tuần này", "the message is kept")

        chat.allowAIAndSend()
        try await eventually("stream") { transport.openedStreams == 1 }
        XCTAssertFalse(chat.needsAIConsent)
        XCTAssertTrue(consent.isAllowed(workspaceID: "ws_synthetic_0001"))
        XCTAssertEqual(chat.draft, "")
        chat.shutdown()
    }

    func testConsentIsAskedPerWorkspace() async throws {
        let consent = self.consent(allowing: ["ws_synthetic_0001"])
        let store = try await readyStore(ControlledTransport(), consent: consent)
        XCTAssertFalse(try XCTUnwrap(store.newConversation()).needsAIConsent)
        XCTAssertFalse(consent.isAllowed(workspaceID: "ws_synthetic_0002"), "a yes in one workspace is not a yes in another")
    }

    func testWithdrawnConsentHandsARejectedTurnBackInsteadOfResending() async throws {
        let transport = ControlledTransport()
        let consent = self.consent()
        let store = try await readyStore(transport, consent: consent)
        let chat = store.conversation(for: store.sessions[0])
        transport.reply("chat/history", json: #"{"session_key":"s","cursor":"0","next_cursor":"0","reset":false,"messages":[]}"#)
        await chat.loadHistory()
        transport.failNextStream(RelayError.server(status: 429, code: "rate_limited", message: "", retryAfterSeconds: 30, requestID: "req-429"))
        chat.draft = "Again"
        chat.send()
        try await eventually("failure") { chat.failure != nil }

        consent.setAllowed(false, workspaceID: "ws_synthetic_0001") // the person turns it off in Settings
        chat.retry()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(transport.openedStreams, 0, "nothing is resent without consent")
        XCTAssertNil(chat.failure)
        XCTAssertEqual(chat.draft, "Again", "the text waits in the composer; sending asks again")
    }

    func testConsentAnswersAreKeptPerServerAndForgottenTogether() {
        let staging = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        staging.setAllowed(true, workspaceID: "ws_a")
        let other = AIConsentStore(server: "other.example.invalid", defaults: defaults)
        XCTAssertFalse(other.isAllowed(workspaceID: "ws_a"), "the same workspace id on another server is not the same workspace")
        other.setAllowed(true, workspaceID: "ws_b")

        let relaunched = AIConsentStore(server: "staging.example.invalid", defaults: defaults)
        XCTAssertTrue(relaunched.isAllowed(workspaceID: "ws_a"), "the answer survives relaunch")
        XCTAssertFalse(relaunched.isAllowed(workspaceID: "ws_b"))

        relaunched.removeAll()
        XCTAssertFalse(AIConsentStore(server: "staging.example.invalid", defaults: defaults).isAllowed(workspaceID: "ws_a"))
        XCTAssertFalse(AIConsentStore(server: "other.example.invalid", defaults: defaults).isAllowed(workspaceID: "ws_b"))
    }

    func testSignOutRemovesEveryDraft() {
        let drafts = ChatDraftStore(fileURL: nil)
        let named = ChatDraftStore.key(workspaceID: "ws", chat: "agent:super-agent:app:direct:usr_synthetic_0001-a1")
        drafts.setDraft("named", for: named)
        let unsent = ChatDraftStore.key(workspaceID: "ws", chat: "\(ChatConversation.newChatPrefix)pending")
        drafts.setDraft("unsent", for: unsent)
        ChatStore.removeAllDrafts(drafts)
        XCTAssertEqual(drafts.draft(for: named), "")
        XCTAssertEqual(drafts.draft(for: unsent), "")
    }
}

private struct StaticTokens: AccessTokenProviding {
    func accessToken() async throws -> String { "dfa_SYNTHETIC_chat" }
}
