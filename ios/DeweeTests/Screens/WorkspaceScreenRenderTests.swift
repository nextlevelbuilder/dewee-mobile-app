@testable import Dewee
import DeweeFeatures
import XCTest

/// Smoke tests for the workspace screens: each one opens against the test relay and shows what the
/// relay answered. The words looked for are the server's own, so they read the same in every language.
@MainActor
final class WorkspaceScreenRenderTests: XCTestCase {
    private func render(
        _ name: String, setUp: (Stage) -> Void, _ act: (Stage) async throws -> Void
    ) async throws {
        _ = try Stage.renderDirectory()
        let stage = try await Stage(setUp: setUp)
        defer { stage.close() }
        do {
            try await act(stage)
        } catch {
            XCTFail("\(name): \(error)")
        }
        try await stage.picture(name, pages: 1)
        XCTAssertEqual(stage.relay.unknownRequests, [], "\(name): the sample has no answer for these")
    }

    func testDevBoxes() async throws {
        try await render("devboxes", setUp: { stage in
            stage.sample.features["devbox"] = stage.sample.on()
            stage.relay.on("GET devboxes") { _ in
                .json([
                    "devboxes": [[
                        "id": "00000000-0000-4000-8000-0000000000b1", "name": "workshop-build", "state": "sleeping",
                        "preset": "small",
                    ]],
                    "truncated": false,
                ])
            }
        }) { stage in
            stage.show(.more(.entry(.devboxes)))
            try await stage.see("workshop-build")
        }
    }

    func testInstalledSkills() async throws {
        try await render("installed-skills", setUp: { stage in
            stage.relay.on("GET installed") { _ in
                .json(["items": [["name": "invoice-reader", "version": "0.3.0", "source": "upload", "status": "active"]]])
            }
        }) { stage in
            stage.show(.more(.entry(.skills)))
            try await stage.see("invoice-reader")
        }
    }

    func testActivity() async throws {
        try await render("activity", setUp: { stage in
            stage.relay.on("GET activity") { _ in
                .json(["rows": [[
                    "at": "2026-12-29T07:00:00Z", "action": "agent.tool_call", "outcome": "denied",
                    "actor_chain": [["kind": "agent", "name": "Stock helper"]],
                ]]])
            }
        }) { stage in
            stage.show(.more(.entry(.activity)))
            try await stage.see("Stock helper")
        }
    }

    func testPauseAll() async throws {
        try await render("pause-all", setUp: { stage in
            stage.relay.on("GET meta") { _ in
                .json([
                    "contract_version": "2026-12-29", "sign_in": ["authorize_path": "/oauth/client/authorize"],
                    "supports": ["workspace_search": true, "automation_controls": true],
                ])
            }
            stage.relay.on("GET automation/status") { _ in
                .json([
                    "active": false, "partial_failure": false, "can_manage": true, "coverage": ["cron"],
                    "totals": ["paused": 0, "failed": 0, "restored": 0, "skipped_modified": 0, "restore_failed": 0],
                    "categories": ["cron": ["running": 1, "paused": 0, "cancelled": 0]], "running": 1,
                ])
            }
        }) { stage in
            try await stage.see(stage.sample.titles[0])
            try await stage.tap(String(localized: "Background work and spend", table: "Controls"))
            try await stage.see(String(localized: "Pause all", table: "Controls"))
        }
    }
}
