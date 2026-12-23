import DeweeCore
import DeweeFeatures
import XCTest

final class ActionabilityTests: XCTestCase {
    private let deadline = Date(timeIntervalSince1970: 1_766_484_600)
    private var before: Date { deadline.addingTimeInterval(-1) }

    func testPendingApprovalClosesAtItsDeadline() throws {
        let pending = try approval()
        XCTAssertEqual(pending.actionability(at: before), .approveOrDeny)
        XCTAssertEqual(pending.actionability(at: deadline), .closed(.expired))
        XCTAssertEqual(try approval(["expires_at": 0]).actionability(at: .distantFuture), .approveOrDeny, "no deadline")
    }

    func testClosedApprovalsTakeNoDecision() throws {
        let cases: [([String: Any], ClosedReason)] = [
            (["status": "approved"], .decided), (["status": "denied"], .decided), (["status": "expired"], .expired),
            (["expired": true], .expired), (["actionable": false], .notActionable),
            (["status": "escalated"], .notActionable), (["command_hash": ""], .notActionable),
        ]
        for (changes, reason) in cases {
            let state = try approval(changes).actionability(at: before)
            XCTAssertEqual(state, .closed(reason), "\(changes)")
            XCTAssertFalse(state.mayApprove || state.mayDeny)
        }
    }

    func testBlockedApprovalCanStillBeDenied() throws {
        let blocked = try approval(["approve_allowed": false, "approve_blocked_reason": "requester_cannot_decide"])
        XCTAssertEqual(blocked.actionability(at: before), .denyOnly(blockedReason: "requester_cannot_decide"))
        XCTAssertEqual(
            try approval(["command": ""]).actionability(at: before), .denyOnly(blockedReason: nil),
            "a command that is not shown is not approved"
        )
        XCTAssertTrue(blocked.actionability(at: before).mayDeny)
    }

    func testWorkflowApprovalNeedsNoCommand() throws {
        let workflow = try approval(["approval_type": "workflow_node", "command": "", "command_hash": ""])
        XCTAssertEqual(workflow.actionability(at: before), .approveOrDeny)
        XCTAssertNil(workflow.decisionHash)
        XCTAssertEqual(try approval().decisionHash, "sha256:abc")
    }

    func testRequester() throws {
        XCTAssertEqual(try approval().requester, .agent(id: "agent-1"), "an agent asking for a person is the requester")
        XCTAssertEqual(try approval(["agent_id": ""]).requester, .person(userID: "user-1"))
        XCTAssertEqual(
            try approval(["agent_id": "", "evidence": ["requested_by_agent_id": "agent-2"]]).requester, .agent(id: "agent-2"))
        XCTAssertEqual(try approval(["agent_id": "", "requester_user_id": ""]).requester, .unknown)
        XCTAssertEqual(try interactionCase(["agent_id": ""]).requester, .unknown)
    }

    func testInteractionDecisions() throws {
        let now = Date(timeIntervalSince1970: 1_766_484_000)
        func decisions(_ changes: [String: Any]) throws -> [InteractionDecision] {
            try interactionCase(changes).decisions(at: now)
        }
        XCTAssertEqual(try decisions([:]), [.approve, .deny, .askMore])
        XCTAssertEqual(try decisions(["can_ask_more": false]), [.approve, .deny])
        XCTAssertEqual(try decisions(["kind": "consultation"]), [.respond, .askMore])
        XCTAssertEqual(try decisions(["kind": "consultation", "action_kind": "ui_action.choice"]), [])
        for closed: [String: Any] in [
            ["can_decide": false], ["state": "approved"], ["state": "paused"], ["action_hash": ""], ["kind": "takeover"],
            ["kind": "vote"], ["deadline": "2020-01-01T00:00:00Z"],
        ] {
            XCTAssertEqual(try decisions(closed), [], "\(closed)")
        }
    }

    func testCaseThatWasNotFullyShownIsNotApproved() throws {
        func fact(_ value: String, withheld: Bool = false) -> [String: Any] {
            ["label": "Body", "value": value, "withheld": withheld]
        }
        let hidden: [[[String: Any]]] = [
            [fact("", withheld: true)], Array(repeating: fact("x"), count: 17), [fact(String(repeating: "x", count: 65_537))],
        ]
        for facts in hidden {
            XCTAssertEqual(try interactionCase(["action_facts": facts]).decisions(at: before), [.deny, .askMore])
        }
        XCTAssertTrue(try interactionCase(["action_facts": Array(repeating: fact("x"), count: 16)]).isFullyShown)
    }

    func testRolesGrantNothingWhenUnknown() throws {
        for role in WorkspaceRole.allCases {
            let manages = role == .owner || role == .admin
            XCTAssertEqual(role.mayDecideForWorkspace, manages, "\(role)")
            XCTAssertEqual(try workTask(status: "running").mayStop(role: role), manages)
            XCTAssertEqual(try teamTask(status: "in_review").mayReview(role: role), manages)
        }
    }

    func testOnlyLiveTasksCanBeStopped() throws {
        XCTAssertTrue(try workTask(status: "running", ["display_state": "needs_human"]).mayStop(role: .owner))
        XCTAssertFalse(try workTask(status: "completed", ["display_state": "needs_human"]).mayStop(role: .owner))
        XCTAssertFalse(try workTask(status: "running", ["display_state": "outcome_unknown"]).mayStop(role: .owner))
        XCTAssertFalse(try workTask(status: "running", ["display_state": "paused"]).mayStop(role: .owner))
        XCTAssertFalse(try teamTask(status: "archived").mayReview(role: .owner))
    }
}
