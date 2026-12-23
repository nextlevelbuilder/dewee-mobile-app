import DeweeAuth
import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class AccountDeletionStoreTests: XCTestCase {
    private let read = "GET account/deletion"
    private let submit = "POST account/deletion"
    private let sendCode = "POST account/deletion/code"
    private let cancel = "POST account/deletion/cancel"

    private func overview(
        _ outcomes: [String] = ["leave", "close"], confirm: [String] = ["w1"], pending: String? = nil,
        blocked: Bool = false, methods: [String] = ["email_code", "password"]
    ) -> [String: Any] {
        [
            "grace_days": 30, "blocked": blocked, "confirm_workspace_ids": confirm, "step_up_methods": methods,
            "pending": pending.map { request($0) } ?? NSNull(),
            "workspaces": outcomes.enumerated().map {
                ["id": "w\($0.offset)", "name": "W\($0.offset)", "outcome": $0.element, "member_count": 3] as [String: Any]
            },
        ]
    }

    private func request(_ status: String) -> [String: Any] {
        ["id": "d1", "status": status, "scheduled_for": "2027-01-22T00:00:00Z", "requested_at": "2026-12-23T00:00:00Z"]
    }

    private func store(
        _ transport: QueuedTransport, signedIn: Flag = Flag(), tokens: AccessTokenProviding = SyntheticTokens()
    ) throws -> AccountDeletionStore {
        AccountDeletionStore(relay: try client(transport), tokens: tokens, isCurrent: { signedIn.isOn })
    }

    /// Everything agreed to, one step before the proof.
    private func ready(_ transport: QueuedTransport, signedIn: Flag = Flag()) async throws -> AccountDeletionStore {
        transport.on(read, .json(200, overview()))
        let store = try store(transport, signedIn: signedIn)
        await store.refresh()
        store.setConfirmed(true, workspaceID: "w1")
        store.understandsConsequences = true
        XCTAssertTrue(store.mayProve)
        return store
    }

    // MARK: Consequences

    private func plan(_ body: [String: Any]) throws -> AccountDeletionPlan {
        AccountDeletionPlan(try JSONDecoder().decode(
            AccountDeletionOverview.self, from: JSONSerialization.data(withJSONObject: body)))
    }

    func testEveryWorkspaceSaysWhatHappensToIt() throws {
        let plan = try plan(overview(["leave", "close", "blocked_transfer_ownership", "blocked_active_subscription", "explode"]))
        XCTAssertEqual(plan.workspaces.map(\.effect), [.leave, .close, .transferOwnershipFirst, .cancelSubscriptionFirst, .unknown])
        XCTAssertEqual(plan.graceDays, 30)
        XCTAssertEqual(plan.workspaces[0].memberCount, 3)
        XCTAssertTrue(plan.isBlocked)
        XCTAssertFalse(plan.isBlockedOtherwise, "the workspaces explain it")
    }

    func testAnythingUnreadableStandsInTheWay() throws {
        XCTAssertFalse(try plan(overview()).isBlocked)
        XCTAssertTrue(try plan(overview(["explode"], confirm: [])).isBlocked)
        XCTAssertTrue(try plan(overview(confirm: ["w1", "w9"])).isBlocked, "a workspace to confirm that is not listed")
        XCTAssertTrue(try plan(overview(blocked: true)).isBlockedOtherwise)
        var nameless = overview(["leave"], confirm: [])
        nameless["workspaces"] = [["outcome": "leave"]]
        XCTAssertTrue(try plan(nameless).isBlocked)
    }

    func testOnlyKnownProofMethodsAreOffered() throws {
        XCTAssertEqual(try plan(overview(methods: ["email_code", "code", "passkey", "password"])).proofMethods, [.emailedCode, .password])
        XCTAssertEqual(try plan(overview(methods: ["passkey"])).proofMethods, [])
    }

    func testEachWorkspaceToCloseAndTheConsequencesMustBeAgreedTo() async throws {
        let transport = QueuedTransport()
        transport.on(read, .json(200, overview(["close", "close", "leave"], confirm: ["w0", "w1"])))
        let store = try store(transport)
        await store.refresh()
        XCTAssertFalse(store.mayProve)
        store.understandsConsequences = true
        store.setConfirmed(true, workspaceID: "w0")
        store.setConfirmed(true, workspaceID: "w2")
        XCTAssertEqual(store.confirmedWorkspaces, ["w0"])
        XCTAssertFalse(store.mayProve)
        await store.submit(.password("p"))
        XCTAssertTrue(transport.requests(submit).isEmpty)
        store.setConfirmed(true, workspaceID: "w1")
        XCTAssertTrue(store.mayProve)
    }

    func testChangedConsequencesMustBeAgreedToAgain() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        await store.refresh()
        XCTAssertTrue(store.mayProve)
        transport.on(read, .json(200, overview(["close", "close"], confirm: ["w1"])))
        await store.refresh()
        XCTAssertFalse(store.mayProve)
        XCTAssertFalse(store.understandsConsequences)
        XCTAssertTrue(store.confirmedWorkspaces.isEmpty)
    }

    // MARK: Proof

    func testAProofIsSentOnlyWhenComplete() {
        XCTAssertTrue(AccountDeletionStore.isComplete(.emailedCode("012345")))
        for code in ["", "12345", "1234567", "12345a", "\u{0661}23456"] {
            XCTAssertFalse(AccountDeletionStore.isComplete(.emailedCode(code)), code)
        }
        XCTAssertFalse(AccountDeletionStore.isComplete(.password("")))
    }

    func testACodeOfUnknownFateMayStillBeEntered() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        transport.on(sendCode, .fail(.timedOut), .json(503, refusal("account_deletion_email_unavailable")),
                     .json(429, refusal("account_deletion_code_rate_limited")),
                     .json(200, ["sent": true, "expires_at": "2026-12-23T00:10:00Z"]))
        await store.sendCode()
        XCTAssertEqual(store.code, .sent(expiresAt: nil))
        XCTAssertEqual(store.notice?.problem, .codeUnconfirmed)
        XCTAssertNotNil(store.notice?.requestID)
        await store.sendCode()
        XCTAssertEqual(store.code, .notSent)
        XCTAssertEqual(store.notice?.problem, .emailUnavailable)
        await store.sendCode()
        XCTAssertEqual(store.notice?.problem, .tooManyAttempts)
        await store.sendCode()
        XCTAssertNil(store.notice)
        guard case .sent(let expiry?) = store.code else { return XCTFail("\(store.code)") }
        XCTAssertEqual(expiry.timeIntervalSince1970, 1_797_984_600)
    }

    // MARK: Request

    func testAConfirmedRequestIsScheduled() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        transport.on(submit, .json(200, ["request": request("pending"), "signed_out_everywhere": true]))
        await store.submit(.emailedCode("123456"))
        guard case .scheduled(let date?) = store.step else { return XCTFail("\(store.step)") }
        XCTAssertEqual(date.timeIntervalSince1970, 1_800_576_000)
        let body = try XCTUnwrap(transport.requests(submit).first?.jsonBody)
        XCTAssertEqual(body["code"] as? String, "123456")
        XCTAssertNil(body["password"])
        XCTAssertEqual(body["confirm_workspace_ids"] as? [String], ["w1"])
        await store.refresh()
        XCTAssertEqual(transport.requests(read).count, 1, "the sign-in is over, so nothing is read with it")
    }

    func testAConfirmedRequestStandsEvenWhenTheSignInEndedMeanwhile() async throws {
        let transport = QueuedTransport()
        let signedIn = Flag()
        let store = try await ready(transport, signedIn: signedIn)
        transport.on(submit, .json(200, ["request": request("pending")]))
        transport.hold(submit)
        let work = Task { await store.submit(.password("p")) }
        try await eventually("the request") { transport.isWaiting }
        XCTAssertTrue(store.isWorking)
        signedIn.end()
        transport.release()
        await work.value
        guard case .scheduled = store.step else { return XCTFail("\(store.step)") }
    }

    func testAWrongProofKeepsEverythingAgreedTo() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        let failed = QueuedTransport.Answer.json(403, refusal("account_deletion_step_up_failed"))
        transport.on(submit, failed, failed, .json(403, refusal("account_deletion_code_expired")))
        await store.submit(.password("p"))
        XCTAssertEqual(store.notice?.problem, .wrongPassword)
        await store.submit(.emailedCode("123456"))
        XCTAssertEqual(store.notice?.problem, .wrongCode)
        await store.submit(.emailedCode("123456"))
        XCTAssertEqual(store.notice?.problem, .codeExpired)
        XCTAssertEqual(store.step, .reviewing)
        XCTAssertEqual(store.phase, .loaded, "a wrong proof is not lost access")
        XCTAssertTrue(store.mayProve)
        XCTAssertEqual(transport.requests(read).count, 1)
    }

    func testAChangedAccountIsReadAgain() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        transport.on(read, .json(200, overview(["leave", "blocked_active_subscription"], confirm: [])))
        transport.on(submit, .json(409, refusal("account_deletion_active_subscription")))
        await store.submit(.password("p"))
        XCTAssertEqual(store.notice?.problem, .consequencesChanged)
        XCTAssertEqual(store.plan?.isBlocked, true)
        XCTAssertFalse(store.mayProve)
    }

    func testAnUnclearRequestIsSettledByReadingAndNeverSentAgain() async throws {
        let transport = QueuedTransport()
        let taken = try await ready(transport)
        transport.on(submit, .fail(.networkConnectionLost))
        transport.on(read, .json(200, overview(pending: "pending")))
        await taken.submit(.password("p"))
        guard case .scheduled = taken.step else { return XCTFail("\(taken.step)") }
        XCTAssertEqual(transport.requests(submit).count, 1)

        let other = QueuedTransport()
        let notTaken = try await ready(other)
        other.on(submit, .json(500, refusal("internal")))
        await notTaken.submit(.password("p"))
        XCTAssertEqual(notTaken.step, .reviewing)
        XCTAssertEqual(notTaken.notice?.problem, .notScheduled)
        XCTAssertEqual(other.requests(submit).count, 1)
    }

    func testAnUnclearRequestStaysUnclearUntilTheServerCanBeRead() async throws {
        let transport = QueuedTransport()
        let store = try await ready(transport)
        transport.on(submit, .fail(.timedOut))
        transport.on(read, .fail(.notConnectedToInternet))
        await store.submit(.password("p"))
        guard case .unconfirmed(signedOut: false, let requestID?) = store.step else { return XCTFail("\(store.step)") }
        XCTAssertFalse(requestID.isEmpty)
        XCTAssertFalse(store.mayProve)
        await store.submit(.password("p"))
        XCTAssertEqual(transport.requests(submit).count, 1)
        transport.on(read, .json(401, refusal("unauthorized")))
        await store.checkAgain()
        guard case .unconfirmed(signedOut: true, _) = store.step else { return XCTFail("\(store.step)") }
        let reads = transport.requests(read).count
        await store.checkAgain()
        XCTAssertEqual(transport.requests(read).count, reads, "this sign-in cannot find out")
    }

    func testTheNextPersonsSignInIsNeverUsed() async throws {
        let transport = QueuedTransport()
        let signedIn = Flag()
        let store = try await ready(transport, signedIn: signedIn)
        signedIn.end()
        await store.submit(.password("p"))
        await store.sendCode()
        XCTAssertTrue(transport.requests(submit).isEmpty)
        XCTAssertTrue(transport.requests(sendCode).isEmpty)
        XCTAssertNil(store.plan)
        XCTAssertEqual(store.phase, .failed(LoadFailure(kind: .signedOut)))
    }

    // MARK: Cancel

    func testAWaitingRequestCanBeTakenBack() async throws {
        let transport = QueuedTransport()
        transport.on(read, .json(200, overview(pending: "pending")), .json(200, overview()))
        transport.on(cancel, .json(200, ["request": request("cancelled")]))
        let store = try store(transport)
        await store.refresh()
        XCTAssertFalse(store.mayProve)
        XCTAssertEqual(store.plan?.mayCancel, true)
        await store.cancelDeletion()
        XCTAssertEqual(store.step, .cancelled)
    }

    func testARequestBeingCarriedOutCannotBeTakenBack() async throws {
        let transport = QueuedTransport()
        transport.on(read, .json(200, overview(pending: "finalizing")))
        let store = try store(transport)
        await store.refresh()
        XCTAssertEqual(store.plan?.mayCancel, false)
        await store.cancelDeletion()
        XCTAssertTrue(transport.requests(cancel).isEmpty)
    }

    func testKeepingTheAccountIsSaidOnlyWhenTheServerHasNoRequest() async throws {
        let transport = QueuedTransport()
        transport.on(read, .json(200, overview(pending: "pending")))
        transport.on(cancel, .fail(.timedOut))
        let store = try store(transport)
        await store.refresh()
        await store.cancelDeletion()
        XCTAssertEqual(store.step, .reviewing)
        XCTAssertNotNil(store.notice)
        XCTAssertNotNil(store.plan?.pending)
        transport.on(read, .json(200, overview()))
        await store.cancelDeletion()
        XCTAssertEqual(store.step, .cancelled)
    }
}
