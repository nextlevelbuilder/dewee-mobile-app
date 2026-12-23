@testable import DeweeAuth
import DeweeNetworking
import DeweeTestSupport
import XCTest

final class AuthSessionTests: XCTestCase {
    private func expiredCredentials(refresh: String = "dfr_initial", clock: TestClock) -> Credentials {
        Credentials(accessToken: "dfa_old", refreshToken: refresh, accessTokenExpiresAt: clock.now.addingTimeInterval(-1), scope: "workspaces chat")
    }

    private func makeSession(store: MemoryTokenStore, relay: RotatingRelay, clock: TestClock) async throws -> AuthSession {
        let session = AuthSession(store: store, endpoint: relay, now: { clock.now })
        try await session.restore()
        return session
    }

    func testTokenGrantFixtureDecodesAndNeverPrintsTokens() throws {
        let grant = try JSONDecoder().decode(TokenGrant.self, from: ConformanceFixtures.data("fixtures/http/auth-exchange-ok.json"))
        XCTAssertEqual(grant.expiresIn, 900)
        XCTAssertEqual(grant.scope, "workspaces chat")
        let credentials = Credentials(grant: grant, receivedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(credentials.accessTokenExpiresAt, Date(timeIntervalSince1970: 900))
        for text in [String(describing: grant), String(reflecting: grant), String(describing: credentials), "\(credentials)"] {
            XCTAssertFalse(text.contains(grant.accessToken), text)
            XCTAssertFalse(text.contains(grant.refreshToken), text)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(TokenGrant.self, from: ConformanceFixtures.data("fixtures/http/auth-reject-token-type.json")))
    }

    func testFreshTokenIsReturnedWithoutRefresh() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(Credentials(accessToken: "dfa_fresh", refreshToken: "dfr_initial", accessTokenExpiresAt: clock.now.addingTimeInterval(600), scope: ""))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        let token = try await session.accessToken()
        XCTAssertEqual(token, "dfa_fresh")
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 0)
    }

    func testConcurrentCallersShareOneRefresh() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)

        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<50 { group.addTask { try await session.accessToken() } }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }

        XCTAssertEqual(Set(tokens), ["dfa_access_1"])
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 1, "a second refresh of the same token would be a replay")
        XCTAssertEqual(store.current?.refreshToken, "dfr_rotated_1", "rotated token persisted")
        let state = await session.state
        XCTAssertEqual(state, .signedIn)
    }

    func testCancelledCallerDoesNotCancelTheRotation() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial", delayNanoseconds: 100_000_000)
        let session = try await makeSession(store: store, relay: relay, clock: clock)

        let first = Task { try await session.accessToken() }
        try await Task.sleep(nanoseconds: 10_000_000)
        first.cancel()
        let token = try await session.accessToken()
        XCTAssertEqual(token, "dfa_access_1")
        XCTAssertEqual(store.current?.refreshToken, "dfr_rotated_1")
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 1)
    }

    func testRestoringAgainNeverBringsBackASpentToken() async throws {
        let clock = TestClock()
        let store = FlakyTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = AuthSession(store: store, endpoint: relay, now: { clock.now })
        try await session.restore()
        _ = try await session.accessToken()
        XCTAssertEqual(store.current?.refreshToken, "dfr_initial", "the store still holds the spent token")

        let restored = try await session.restore()
        XCTAssertTrue(restored)
        let token = try await session.accessToken()
        XCTAssertEqual(token, "dfa_access_1")
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 1, "the spent token is a replay that would end the sign-in")
    }

    func testRestoringAfterSignOutStaysSignedOut() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let session = try await makeSession(store: store, relay: RotatingRelay(initialRefreshToken: "dfr_initial"), clock: clock)
        await session.signOut()
        // A Keychain that refused the delete still holds the old item.
        try store.save(expiredCredentials(clock: clock))
        let restored = try await session.restore()
        XCTAssertFalse(restored)
        let state = await session.state
        XCTAssertEqual(state, .signedOut(.userSignedOut))
    }

    func testSequentialRefreshesRotate() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        _ = try await session.accessToken()
        clock.advance(900)
        let second = try await session.accessToken()
        XCTAssertEqual(second, "dfa_access_2")
        XCTAssertEqual(store.current?.refreshToken, "dfr_rotated_2")
    }

    func testReplayedRefreshTokenSignsOutAndClearsStore() async throws {
        let clock = TestClock()
        // The stored token was already rotated elsewhere: presenting it is a replay.
        let store = MemoryTokenStore(expiredCredentials(refresh: "dfr_stale", clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_live")
        let session = try await makeSession(store: store, relay: relay, clock: clock)

        do {
            _ = try await session.accessToken()
            XCTFail("expected sessionEnded")
        } catch {
            XCTAssertEqual(error as? AuthError, .sessionEnded(requestID: "req-replay"))
        }
        XCTAssertNil(store.current)
        let state = await session.state
        XCTAssertEqual(state, .signedOut(.sessionEnded))
        do {
            _ = try await session.accessToken()
            XCTFail("expected signedOut")
        } catch {
            XCTAssertEqual(error as? AuthError, .signedOut)
        }
    }

    private func freshCredentials(refresh: String = "dfr_initial", clock: TestClock) -> Credentials {
        Credentials(accessToken: "dfa_old", refreshToken: refresh, accessTokenExpiresAt: clock.now.addingTimeInterval(600), scope: "")
    }

    func testManyRefusedCallsShareOneRefresh() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(freshCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<50 { group.addTask { try await session.refreshAfterUnauthorized(rejected: "dfa_old") } }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        XCTAssertEqual(tokens, Array(repeating: "dfa_access_1", count: 50))
        let late = try await session.refreshAfterUnauthorized(rejected: "dfa_old")
        XCTAssertEqual(late, "dfa_access_1", "a refusal of an older token says nothing about the current one")
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 1)
    }

    func testARefusedTokenWhoseRefreshIsRefusedEndsTheSignInWithItsReason() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(freshCredentials(refresh: "dfr_ended_elsewhere", clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_live")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        do {
            _ = try await session.refreshAfterUnauthorized(rejected: "dfa_old")
            XCTFail("expected the sign-in to end")
        } catch {
            XCTAssertEqual(error as? AuthError, .sessionEnded(requestID: "req-replay"))
        }
        let state = await session.state
        XCTAssertEqual(state, .signedOut(.sessionEnded))
        XCTAssertNil(store.current)
    }

    func testARefusedTokenWhileOfflineKeepsTheSignIn() async throws {
        let clock = TestClock()
        let original = freshCredentials(clock: clock)
        let store = MemoryTokenStore(original)
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        await relay.setMode(.offline)
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        do {
            _ = try await session.refreshAfterUnauthorized(rejected: "dfa_old")
            XCTFail("expected refreshUnavailable")
        } catch let AuthError.refreshUnavailable(underlying) {
            XCTAssertTrue(underlying.isOffline)
        }
        XCTAssertEqual(store.current, original)
        await relay.setMode(.normal)
        let token = try await session.refreshAfterUnauthorized(rejected: "dfa_old")
        XCTAssertEqual(token, "dfa_access_1")
    }

    func testARefusalUnderAnEarlierSignInNeverGetsTheNextOnesToken() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(freshCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        await session.signOut()
        try await session.signIn(with: TokenGrant(accessToken: "dfa_next", expiresIn: 900, refreshToken: "dfr_next", scope: ""))
        do {
            _ = try await session.refreshAfterUnauthorized(rejected: "dfa_old")
            XCTFail("a request of the last sign-in must not go out for the next one")
        } catch {
            XCTAssertEqual(error as? AuthError, .signedOut)
        }
        let calls = await relay.refreshCalls
        XCTAssertEqual(calls, 0)
    }

    func testOfflineOrServerFailureKeepsCredentials() async throws {
        let clock = TestClock()
        let original = expiredCredentials(clock: clock)
        let store = MemoryTokenStore(original)
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)

        for mode in [RotatingRelay.Mode.offline, .serverError] {
            await relay.setMode(mode)
            do {
                _ = try await session.accessToken()
                XCTFail("expected refreshUnavailable")
            } catch let AuthError.refreshUnavailable(underlying) {
                XCTAssertNotNil(underlying.requestID)
            }
            XCTAssertEqual(store.current, original)
            let state = await session.state
            XCTAssertEqual(state, .signedIn)
        }
        await relay.setMode(.normal)
        let token = try await session.accessToken()
        XCTAssertEqual(token, "dfa_access_1")
    }

    func testSignOutClearsLocallyAndRevokes() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        let generationBefore = await session.generation

        let confirmed = await session.signOut()
        XCTAssertTrue(confirmed)
        XCTAssertNil(store.current)
        let revoked = await relay.revokedTokens
        XCTAssertEqual(revoked, ["dfr_initial"])
        let state = await session.state
        XCTAssertEqual(state, .signedOut(.userSignedOut))
        let generationAfter = await session.generation
        XCTAssertGreaterThan(generationAfter, generationBefore)
    }

    func testSignOutOfflineStillSignsOutLocally() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        await relay.setMode(.offline)
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        let confirmed = await session.signOut()
        XCTAssertFalse(confirmed)
        XCTAssertNil(store.current)
    }

    func testRefreshFinishingAfterSignOutIsDiscarded() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial", delayNanoseconds: 100_000_000)
        let session = try await makeSession(store: store, relay: relay, clock: clock)

        let pending = Task { try await session.accessToken() }
        try await Task.sleep(nanoseconds: 20_000_000)
        await session.signOut()
        do {
            _ = try await pending.value
            XCTFail("a refresh that lands after sign-out must not hand out a token")
        } catch {
            XCTAssertEqual(error as? AuthError, .signedOut)
        }
        XCTAssertNil(store.current, "late result must not be persisted")
    }

    func testFailedSaveAfterRotationKeepsNewTokensAndNeverReplays() async throws {
        let clock = TestClock()
        let store = FlakyTokenStore(expiredCredentials(clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_initial")
        let session = AuthSession(store: store, endpoint: relay, now: { clock.now })
        try await session.restore()

        let first = try await session.accessToken()
        XCTAssertEqual(first, "dfa_access_1", "a storage failure must not drop the new grant")
        var pending = await session.persistencePending
        XCTAssertTrue(pending)

        clock.advance(900)
        // The relay accepts only dfr_rotated_1 now; replaying dfr_initial would end the sign-in.
        let second = try await session.accessToken()
        XCTAssertEqual(second, "dfa_access_2")
        let state = await session.state
        XCTAssertEqual(state, .signedIn)

        store.setFailSaves(false)
        _ = try await session.accessToken()
        pending = await session.persistencePending
        XCTAssertFalse(pending)
        XCTAssertEqual(store.current?.refreshToken, "dfr_rotated_2", "retried save persists the live token")
    }

    func testStateUpdatesReportSessionEnded() async throws {
        let clock = TestClock()
        let store = MemoryTokenStore(expiredCredentials(refresh: "dfr_stale", clock: clock))
        let relay = RotatingRelay(initialRefreshToken: "dfr_live")
        let session = try await makeSession(store: store, relay: relay, clock: clock)
        _ = try? await session.accessToken()
        var iterator = session.stateUpdates.makeAsyncIterator()
        let restored = await iterator.next()
        let ended = await iterator.next()
        XCTAssertEqual(restored, .signedIn)
        XCTAssertEqual(ended, .signedOut(.sessionEnded))
    }
}
