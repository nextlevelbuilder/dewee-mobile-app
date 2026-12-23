import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

final class DecisionOutcomeTests: XCTestCase {
    private func error(_ status: Int, _ code: String) -> RelayError {
        .server(status: status, code: code, message: "synthetic", retryAfterSeconds: nil, requestID: "req-1")
    }

    private func refused(_ code: String, _ reason: String?, priors: [PriorApproval] = []) -> DecisionResult {
        DecisionResult(failure: ApprovalRefusal(
            relayError: error(409, code), reason: reason, live: nil, priorApprovals: priors))
    }

    func testRefusalReasons() {
        let cases: [(String, String?, DecisionOutcome)] = [
            ("approval_expired", nil, .expired),
            ("approval_conflict", "expired", .expired),
            ("interaction_conflict", "case_expired", .expired),
            ("approval_conflict", "already_decided", .resolvedElsewhere),
            ("interaction_conflict", "already_resolved", .resolvedElsewhere),
            ("approval_conflict", "command_changed", .changed),
            ("interaction_conflict", "action_mismatch", .changed),
            ("action_closed", "state_changed", .changed),
            ("approval_conflict", "approval_run_not_waiting", .withdrawn),
            ("approval_conflict", "requester_cannot_decide", .refused(.conflict, reason: "requester_cannot_decide")),
            ("action_closed", "retry_budget_exhausted", .refused(.conflict, reason: "retry_budget_exhausted")),
            ("approval_conflict", "a_newer_reason", .refused(.conflict, reason: "a_newer_reason")),
            ("approval_conflict", nil, .refused(.conflict, reason: nil)),
            ("approval_conflict", "idempotency_key_reused", .unknown),
            ("decision_outcome_unknown", nil, .unknown),
        ]
        for (code, reason, outcome) in cases {
            let result = refused(code, reason)
            XCTAssertEqual(result.outcome, outcome, "\(code) \(reason ?? "-")")
            XCTAssertEqual(result.requestID, "req-1")
        }
        let prior = PriorApproval(id: "ap-0", executedAt: RelayTime(epoch: 1))
        XCTAssertEqual(
            refused("approval_conflict", "approval_prior_outcome_unknown", priors: [prior]).outcome, .earlierRunUnknown([prior]))
    }

    func testOnlyACertainRefusalIsShownAsOne() {
        XCTAssertEqual(DecisionResult(failure: error(403, "forbidden")).outcome, .refused(.denied, reason: nil))
        XCTAssertEqual(DecisionResult(failure: error(401, "token_expired")).outcome, .refused(.signedOut, reason: nil))
        XCTAssertEqual(DecisionResult(failure: error(404, "not_found")).outcome, .gone)
        for failure: Error in [
            error(500, "internal_error"), error(503, "runtime_unavailable"), error(408, "timeout"),
            RelayError.transport(code: -1001, requestID: "req-1"), CancellationError(),
        ] {
            XCTAssertEqual(DecisionResult(failure: failure).outcome, .unknown, "\(failure)")
        }
        XCTAssertEqual(DecisionResult(failure: RelayError.transport(code: -1001, requestID: "req-1")).requestID, "req-1")
    }

    func testApprovalAnswerMustCarryTheDecision() throws {
        let cases: [(ApprovalDecision, String, DecisionOutcome)] = [
            (.approve, "approved", .resolved), (.deny, "denied", .resolved),
            (.approve, "denied", .resolvedElsewhere), (.deny, "approved", .resolvedElsewhere),
            (.approve, "expired", .expired), (.approve, "pending", .unknown), (.deny, "escalated", .unknown),
        ]
        for (decision, status, outcome) in cases {
            XCTAssertEqual(DecisionOutcome(decision, answer: try approval(["status": status])), outcome, "\(decision) \(status)")
        }
    }

    func testInteractionAnswerMustCarryTheDecision() throws {
        let confirmed: [InteractionDecision: Set<InteractionState>] = [
            .approve: [.approved, .executing, .completed, .failed], .deny: [.denied], .respond: [.responded], .askMore: [.pending],
        ]
        for decision in InteractionDecision.allCases {
            for state in InteractionState.allCases {
                let outcome = DecisionOutcome(decision, answer: try interactionCase(["state": state.rawValue]))
                XCTAssertEqual(outcome == .resolved, confirmed[decision]!.contains(state), "\(decision) \(state)")
                if state == .unknown { XCTAssertEqual(outcome, .unknown) }
            }
        }
    }

    func testStopAndReviewAnswers() throws {
        XCTAssertEqual(DecisionOutcome(stopped: try workTask(status: "cancelled")), .resolved)
        XCTAssertEqual(DecisionOutcome(stopped: try workTask(status: "completed")), .resolvedElsewhere)
        XCTAssertEqual(DecisionOutcome(stopped: try workTask(status: "running")), .unknown)
        XCTAssertEqual(DecisionOutcome(stopped: try workTask(status: "cancelled", ["display_state": "newer"])), .unknown)
        XCTAssertEqual(DecisionOutcome(.approve, reviewed: try teamTask(status: "completed")), .resolved)
        XCTAssertEqual(DecisionOutcome(.deny, reviewed: try teamTask(status: "cancelled")), .resolved)
        XCTAssertEqual(DecisionOutcome(.deny, reviewed: try teamTask(status: "completed")), .resolvedElsewhere)
        XCTAssertEqual(DecisionOutcome(.approve, reviewed: try teamTask(status: "in_review")), .unknown)
    }

    func testRevokeCountsOnlyForTheSameRevokedDevice() throws {
        func device(_ state: String) throws -> PairedDevice {
            try JSONDecoder().decode(PairedDevice.self, from: WorkSamples.json(["id": "d1", "kind": "computer", "state": state]))
        }
        XCTAssertEqual(DecisionOutcome(revoked: try device("revoked"), id: "d1"), .resolved)
        XCTAssertEqual(DecisionOutcome(revoked: try device("revoked"), id: "d2"), .unknown)
        XCTAssertEqual(DecisionOutcome(revoked: try device("offline"), id: "d1"), .unknown)
    }
}
