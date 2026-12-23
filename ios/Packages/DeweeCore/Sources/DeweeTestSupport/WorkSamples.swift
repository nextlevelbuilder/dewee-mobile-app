import Foundation

/// Synthetic approvals, cases and tasks shaped like the relay's answers, for tests that change a
/// field or two.
public enum WorkSamples {
    public static let uuid = "7b0f7a34-52c1-4b8e-9d55-0c1f6f2a9d10"

    /// A pending command approval that expires at `1_766_484_600`.
    public static func approval(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "id": "ap-1", "external_id": "ext-1", "approval_type": "exec_shell", "agent_id": "agent-1",
            "session_key": "agent:helper:app:direct:u1", "requester_user_id": "user-1", "command_summary": "make report",
            "command": "make report", "command_hash": "sha256:abc", "risk_class": "low", "working_directory": "/work",
            "matched_rule": "", "request_reason": "", "expected_effects": "", "status": "pending", "display_state": "pending",
            "resolver_user_id": "", "decision_reason": "", "execution_outcome": "", "created_at": 1_766_484_000,
            "updated_at": 1_766_484_000, "resolved_at": 0, "executed_at": 0, "expires_at": 1_766_484_600,
            "expired": false, "actionable": true, "approve_allowed": true, "evidence": [String: String](),
        ].merging(changes) { $1 }
    }

    /// A pending approval case the member can decide.
    public static func interactionCase(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "id": uuid, "code": "C-1", "kind": "approval", "state": "pending", "agent_id": "agent-1", "agent_key": "helper",
            "agent_name": "Helper", "action_kind": "send_email", "action_hash": "sha256:def", "action_summary": "Send a mail",
            "action_facts": [["label": "To", "value": "a customer", "withheld": false] as [String: Any]], "risk": "low",
            "deadline": "", "decision": "", "decided_by": "", "decided_at": "",
            "delivery": ["status": "delivered", "reason": ""], "can_decide": true, "can_ask_more": true, "trace_id": "",
            "created_at": "2026-12-20T10:00:00Z", "updated_at": "2026-12-20T10:00:00Z", "command_execution": NSNull(),
            "requester_user_id": "user-1", "run_id": "", "grant_expires_at": "", "response": "", "execution_result": "",
            "executed_at": "", "closed_reason": "", "closed_at": "",
        ].merging(changes) { $1 }
    }

    public static func task(status: String, _ changes: [String: Any] = [:]) -> [String: Any] {
        ["id": uuid, "subject": "Write the report", "status": status].merging(changes) { $1 }
    }

    /// An error envelope; `beside` holds what a route sends next to `error`.
    public static func error(
        _ code: String, reason: String? = nil, details: [String: Any] = [:], beside: [String: Any] = [:]
    ) -> [String: Any] {
        var details = details
        details["reason"] = reason
        return ["error": ["code": code, "message": "synthetic", "details": details] as [String: Any]].merging(beside) { $1 }
    }

    public static func json(_ object: [String: Any]) -> Data {
        // Only called with the literals of a test.
        try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }
}
