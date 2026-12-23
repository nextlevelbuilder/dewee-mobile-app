import DeweeCore
@testable import DeweeNetworking
import DeweeTestSupport
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What happens to a request whose access token the server refuses.
final class RefusedTokenTests: XCTestCase {
    private struct Turn: Encodable { let message: String }

    private let refused = RecordingTransport.Reply.response(
        status: 401, body: Data(#"{"error":{"code":"token_revoked","message":""}}"#.utf8))

    private func makeClient(_ transport: HTTPTransport) throws -> RelayClient {
        RelayClient(
            configuration: try RelayConfiguration(
                baseURL: URL(string: "https://relay.staging.example.invalid/api/client/v1")!, clientID: ""),
            transport: transport)
    }

    private func header(_ name: String, _ transport: RecordingTransport) -> [String?] {
        transport.requests.map { $0.value(forHTTPHeaderField: name) }
    }

    func testAReadIsRepeatedOnceWithTheFreshTokenAndTheSameRequestID() async throws {
        let transport = RecordingTransport([
            refused, .response(status: 200, body: try ConformanceFixtures.data("fixtures/http/workspaces-ok.json")),
        ])
        let tokens = RenewingTokens(first: "dfa_old", fresh: ["dfa_new"])
        let list = try await makeClient(transport).workspaces(tokens: tokens)
        XCTAssertFalse(list.workspaces.isEmpty)
        XCTAssertEqual(header("Authorization", transport), ["Bearer dfa_old", "Bearer dfa_new"])
        let ids = header("X-Request-Id", transport)
        XCTAssertNotNil(ids[0])
        XCTAssertEqual(ids[0], ids[1], "one operation for the server and for support")
        let rejected = await tokens.rejected
        XCTAssertEqual(rejected, ["dfa_old"])
    }

    func testAFreshTokenThatIsRefusedTooDoesNotLoop() async throws {
        let transport = RecordingTransport([refused, refused])
        let tokens = RenewingTokens(first: "dfa_old", fresh: ["dfa_new", "dfa_newer"])
        do {
            _ = try await makeClient(transport).workspaces(tokens: tokens)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual((error as? RelayError)?.kind, .signedOut)
        }
        let rejected = await tokens.rejected
        XCTAssertEqual(rejected, ["dfa_old"])
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testAWriteIsRepeatedWithTheSameKeyAndBody() async throws {
        let transport = RecordingTransport([refused, .failure(URLError(.timedOut))])
        do {
            _ = try await makeClient(transport).stopTask(
                workspaceID: "ws1", taskID: "11111111-1111-4111-8111-111111111111", idempotencyKey: "key-12345678",
                tokens: RenewingTokens(first: "dfa_old", fresh: ["dfa_new"]))
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual((error as? RelayError)?.kind, .offline, "the repeated write has an unknown outcome and is not sent again")
        }
        XCTAssertEqual(header("Idempotency-Key", transport), ["key-12345678", "key-12345678"])
        XCTAssertEqual(transport.requests[0].httpBody, transport.requests[1].httpBody)
    }

    func testAnUploadIsRepeatedWhole() async throws {
        let stored = Data(#"{"id":"m1","name":"a.txt","mime_type":"text/plain","size":2}"#.utf8)
        let transport = RecordingTransport([refused, .response(status: 200, body: stored)])
        _ = try? await makeClient(transport).uploadChatMedia(
            workspaceID: "ws1", data: Data("hi".utf8), fileName: "a.txt", contentType: "text/plain",
            tokens: RenewingTokens(first: "dfa_old", fresh: ["dfa_new"]))
        XCTAssertEqual(header("Authorization", transport), ["Bearer dfa_old", "Bearer dfa_new"])
        XCTAssertNotNil(transport.requests[0].httpBody)
        XCTAssertEqual(transport.requests[0].httpBody, transport.requests[1].httpBody)
    }

    func testARefusedRefreshIsWhatTheCallerHears() async throws {
        let transport = RecordingTransport([refused])
        do {
            _ = try await makeClient(transport).workspaces(tokens: RenewingTokens(first: "dfa_old", fresh: []))
            XCTFail("expected the refresh to fail")
        } catch {
            XCTAssertTrue(error is RefreshRefused, "\(error)")
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testOnlyTheServersOwnRefusalOfTheTokenIsRepeated() async throws {
        for reply in [
            RecordingTransport.Reply.response(status: 403, body: Data(#"{"error":{"code":"forbidden","message":""}}"#.utf8)),
            .response(status: 401, body: Data("<html>proxy</html>".utf8)),
            .failure(URLError(.networkConnectionLost)),
        ] {
            let transport = RecordingTransport([reply])
            let tokens = RenewingTokens(first: "dfa_old", fresh: ["dfa_new"])
            _ = try? await makeClient(transport).workspaces(tokens: tokens)
            XCTAssertEqual(transport.requests.count, 1)
            let rejected = await tokens.rejected
            XCTAssertEqual(rejected, [])
        }
    }

    func testAnAuthRouteNeverRefreshes() async throws {
        let transport = RecordingTransport([refused])
        do {
            let _: RelayMeta = try await makeClient(transport).postUnauthenticated(["auth", "refresh"], body: Turn(message: ""))
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual((error as? RelayError)?.status, 401)
        }
    }

    func testATurnRefusedBeforeItsStreamOpensIsSentAgainOnce() async throws {
        let answer = Data("event: chat.completed\ndata: {}\n\n".utf8)
        let transport = RecordingTransport([refused, .stream(status: 200, chunks: [answer])])
        let stream = try await makeClient(transport).openChatStream(
            workspaceID: "ws1", body: Turn(message: "hi"), tokens: RenewingTokens(first: "dfa_old", fresh: ["dfa_new"]))
        XCTAssertEqual(header("Authorization", transport), ["Bearer dfa_old", "Bearer dfa_new"])
        XCTAssertEqual(header("X-Request-Id", transport), [stream.requestID, stream.requestID])
        XCTAssertEqual(transport.requests[0].httpBody, transport.requests[1].httpBody)

        let twice = RecordingTransport([refused, refused])
        do {
            _ = try await makeClient(twice).openChatStream(
                workspaceID: "ws1", body: Turn(message: "hi"), tokens: RenewingTokens(first: "dfa_old", fresh: ["dfa_new", "dfa_newer"]))
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual((error as? RelayError)?.status, 401)
        }
        XCTAssertEqual(twice.requests.count, 2)
    }

    func testATurnThatMayHaveBeenAcceptedIsNeverSentAgain() async throws {
        for reply in [
            RecordingTransport.Reply.failure(URLError(.networkConnectionLost)), .response(status: 502, body: Data()),
            .stream(status: 200, chunks: [Data("event: chat.delta\ndata: {}\n\n".utf8)]),
        ] {
            let transport = RecordingTransport([reply])
            do {
                let stream = try await makeClient(transport).openChatStream(
                    workspaceID: "ws1", body: Turn(message: "hi"), tokens: RenewingTokens(first: "dfa_old", fresh: ["dfa_new"]))
                for try await _ in stream.events {}
                XCTFail("expected a failure")
            } catch {}
            XCTAssertEqual(transport.requests.count, 1)
        }
    }

    func testATurnThePersonLeftDuringTheRefreshIsNotSent() async throws {
        let transport = RecordingTransport([refused])
        let client = try makeClient(transport)
        let turn = Task { () -> Bool in
            do {
                _ = try await client.openChatStream(workspaceID: "ws1", body: Turn(message: "hi"), tokens: LeavingTokens())
                return false
            } catch { return error is CancellationError }
        }
        let wasCancelled = await turn.value
        XCTAssertTrue(wasCancelled)
        XCTAssertEqual(transport.requests.count, 1)
    }

    /// The person leaves while the refresh, which cannot be cancelled, goes on and succeeds.
    private struct LeavingTokens: AccessTokenProviding {
        func accessToken() async throws -> String { "dfa_old" }
        func refreshAfterUnauthorized(rejected: String) async throws -> String {
            withUnsafeCurrentTask { $0?.cancel() }
            return "dfa_new"
        }
    }
}
