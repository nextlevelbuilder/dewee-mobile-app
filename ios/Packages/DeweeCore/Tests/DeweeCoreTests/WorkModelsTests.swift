import DeweeCore
import DeweeTestSupport
import XCTest

final class WorkModelsTests: XCTestCase {
    func testWorkspaceRoleAndStatusFailClosed() throws {
        let list: WorkspaceList = try decodeJSON("""
        {"workspaces":[{"id":"a","name":"A","role":"operator","status":"active"},
                       {"id":"b","name":"B","role":"emperor","status":"paused"},
                       {"id":"c","name":"C","role":"admin","status":"not_ready"},{"id":"d","name":"D"}]}
        """)
        XCTAssertEqual(list.workspaces.map(\.role), [.operatorRole, .unknown, .admin, .unknown])
        XCTAssertEqual(list.workspaces.map(\.status), [.active, .unknown, .notReady, .unknown])
        XCTAssertEqual(list.workspaces.map(\.status.isUsable), [true, false, false, false])
    }

    func testCapabilitiesReadOptionalPartsAndNeverTrustUnknownOnes() throws {
        let value: WorkspaceCapabilities = try decodeJSON("""
        {"contract_version":"1","features":{
          "chat":{"state":"on","children":{"files":{"state":"on"},"attachments":{"state":7},"run_status":{"state":"on","reason":"because"}}},
          "work":{"state":"maybe"},"search":{"state":"on"},"agents":{"state":"off"}},
         "computer_use":{"state":"on"},"feature_flags":{"state":"forbidden","reason":"forbidden"}}
        """)
        XCTAssertTrue(value.state(of: .chat, child: "files").isUsable)
        XCTAssertFalse(value.state(of: .chat, child: "attachments").isUsable)
        XCTAssertFalse(value.state(of: .chat, child: "run_status").isUsable, "on with a reason nobody knows is not trusted")
        XCTAssertEqual(value.state(of: .work), .unknown("maybe"))
        XCTAssertTrue(value.state(of: .search).isUsable)
        XCTAssertEqual(value.state(of: .sources), .unsupported)
        XCTAssertTrue(value.computerUse.state.isUsable)
        XCTAssertEqual(value.featureFlags.state, .forbidden)
        let older: WorkspaceCapabilities = try decodeJSON(#"{"contract_version":"1","features":{}}"#)
        XCTAssertEqual(older.featureFlags.state, .unsupported)
        XCTAssertEqual(older.computerUse.state, .unsupported)
        let odd: WorkspaceCapabilities = try decodeJSON(#"{"contract_version":"1","features":{"new":{"level":3},"chat":{"state":"on"}}}"#)
        XCTAssertEqual(odd.state(of: "new"), .unsupported)
        XCTAssertTrue(odd.state(of: .chat).isUsable)
    }

    func testTaskDisplayStateWinsOverStatus() throws {
        let list: WorkTaskList = try decodeJSON("""
        {"has_more":true,"tasks":[
          {"id":"1","subject":"A","status":"completed","display_state":"needs_human","progress_percent":240},
          {"id":"2","status":"cancelled","created_at":"2026-12-20T10:00:00Z"},
          {"id":"3","status":"running","display_state":"levitating"},
          {"id":"4","status":"completed","display_state":"outcome_unknown"},
          {"id":"5","status":"completed","display_state":3},
          {"id":"6","status":"completed","display_state":""},
          {"subject":"no id"}]}
        """)
        XCTAssertEqual(list.tasks.items.map(\.state), [.needsHuman, .stopped, .unknown, .outcomeUnknown, .unknown, .completed])
        XCTAssertEqual(list.tasks.unreadableCount, 1)
        XCTAssertEqual(list.tasks.items[0].progressPercent, 100)
        XCTAssertNotNil(list.tasks.items[1].createdAt)
        XCTAssertTrue(list.hasMore)
    }

    func testTaskLinksAndOutcomeAreReadWhenTheServerSendsThem() throws {
        let list: WorkTaskList = try decodeJSON("""
        {"tasks":[
          {"id":"1","status":"failed","description":"Look into it","session_key":"agent:helper:app:direct:u1","run_id":"r-1",
           "result":"Half done","termination_reason":"budget","trace":{"trace_id":"t-1"},"parent_agent_key":"helper"},
          {"id":"2","status":"cancelled","stopped_reason":"asked","termination_reason":"other","agent_key":"a","parent_agent_key":"b"},
          {"id":"3","status":"running","session_key":"","run_id":7,"trace":"none","result":null}]}
        """)
        let tasks = list.tasks.items
        XCTAssertEqual(tasks.map(\.agentKey), ["helper", "a", nil])
        XCTAssertEqual(tasks.map(\.sessionKey), ["agent:helper:app:direct:u1", nil, nil])
        XCTAssertEqual(tasks.map(\.runID), ["r-1", nil, nil])
        XCTAssertEqual(tasks.map(\.stoppedReason), ["budget", "asked", nil])
        XCTAssertEqual(tasks.map(\.traceID), ["t-1", nil, nil])
        XCTAssertEqual(tasks[0].result, "Half done")
        XCTAssertEqual(tasks[0].description, "Look into it")
        XCTAssertNil(tasks[2].result)
    }

    func testTeamTaskStatus() throws {
        let list: TeamTaskList = try decodeJSON("""
        {"tasks":[{"id":"1","identifier":"T-1","subject":"A","status":"in_review"},{"id":"2","status":"resting"}]}
        """)
        XCTAssertEqual(list.tasks.items.map(\.status), [.inReview, .unknown])
        XCTAssertEqual(list.tasks.items[0].reference, "T-1")
        XCTAssertFalse(list.hasMore)
    }

    func testTimesReadSecondsMillisecondsAndUnset() throws {
        struct Holder: Decodable { let times: [RelayTime] }
        let holder: Holder = try decodeJSON(#"{"times":[1766484000,1766484000000,0,"2025-12-23T10:00:00Z",""]}"#)
        let expected = Date(timeIntervalSince1970: 1_766_484_000)
        XCTAssertEqual(holder.times.map(\.date), [expected, expected, nil, expected, nil])
    }

    func testDeletionProofIsSentButNeverPrinted() throws {
        let body = AccountDeletionConfirmation(proof: .password("synthetic-secret"), confirmWorkspaceIDs: ["w1"])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(body), as: UTF8.self), #"{"confirm_workspace_ids":["w1"],"password":"synthetic-secret"}"#)
        XCTAssertFalse("\(body)".contains("synthetic-secret"))
        XCTAssertFalse(String(reflecting: body).contains("synthetic-secret"))
        var dumped = ""
        dump(body, to: &dumped)
        XCTAssertFalse(dumped.contains("synthetic-secret"))
    }

    func testDeletionOverviewIsBlockedByAnythingUnexplained() throws {
        func blocked(_ json: String) throws -> Bool {
            let value: AccountDeletionOverview = try decodeJSON("{\"blocked\":\(json)}")
            return value.isBlocked
        }
        XCTAssertFalse(try blocked("null"))
        XCTAssertFalse(try blocked("false"))
        XCTAssertFalse(try blocked("[]"))
        XCTAssertTrue(try blocked(#"{"reason":"owner"}"#))
        XCTAssertTrue(try blocked(#""sole_owner""#))
        XCTAssertThrowsError(try { let _: AccountDeletionOverview = try decodeJSON(#"{"confirm_workspace_ids":[1]}"#) }())
    }

    func testSearchHidesResultsOfARefusedSection() throws {
        let results: WorkspaceSearchResults = try decodeJSON("""
        {"sections":[
          {"scope":"knowledge","status":"ok","total":1,"total_capped":false,"next_cursor":"n","results":[
            {"id":"1","kind":"document","title":[{"text":"a\\u202e\\nb/c","match":true}],"open":{"document_id":"d","x":1}}]},
          {"scope":"tasks","status":"forbidden","total":9,"total_capped":true,"next_cursor":"n","results":[{"id":"2","kind":"task","title":[]}]},
          {"scope":"agents","status":"dreaming","total":1,"total_capped":false,"results":[{"id":"3","kind":"agent","title":[]}]},
          {"scope":"planets","status":"ok","total":0,"total_capped":false,"results":[]}]}
        """)
        XCTAssertEqual(results.sections.map(\.scope), [.knowledge, .tasks, .agents])
        XCTAssertEqual(results.section(.knowledge)?.results.first?.titleText, "a b/c")
        XCTAssertEqual(results.section(.knowledge)?.results.first?.open, ["document_id": "d"])
        XCTAssertEqual(results.section(.tasks)?.total, 0)
        XCTAssertNil(results.section(.tasks)?.nextCursor)
        XCTAssertEqual(results.section(.agents)?.results, [])
    }

    func testSearchRequestBounds() {
        XCTAssertNil(WorkspaceSearchRequest(query: " a ", scopes: [.tasks]))
        XCTAssertNil(WorkspaceSearchRequest(query: "ab", scopes: []))
        XCTAssertNil(WorkspaceSearchRequest(query: "ab", scopes: [.unknown]))
        XCTAssertNil(WorkspaceSearchRequest(query: "ab", scopes: [.tasks, .agents], cursor: "c"))
        XCTAssertNil(WorkspaceSearchRequest(query: "ab", scopes: [.tasks], limit: 51))
        XCTAssertEqual(WorkspaceSearchRequest(query: " ab ", scopes: [.agents, .knowledge, .agents])?.scopes, [.knowledge, .agents])
    }

    func testMonthlyCapIsTheLowestOnTheWholeWorkspace() throws {
        func policy(_ id: String, _ micros: String, agent: String = "null", enabled: Bool = true, window: String = "month") -> String {
            """
            {"id":"\(id)","agent_id":\(agent),"provider_id":null,"provider_type":null,"model_id":null,"run_origin":null,
             "window":"\(window)","max_tokens":null,"max_cost_micros":\(micros),"source":"ui","enabled":\(enabled),
             "priority":0,"created_at":"","updated_at":""}
            """
        }
        let rows = [policy("a", "9000000"), policy("b", "5000000"), policy("c", "1", agent: "\"x\""), policy("d", "1", enabled: false),
                    policy("e", "1", window: "day"), policy("f", "null")]
        let caps: UsageCaps = try decodeJSON("{\"policies\":[\(rows.joined(separator: ","))],\"utilization\":[]}")
        XCTAssertEqual(caps.monthlyWorkspaceCap?.id, "b")
        XCTAssertEqual(caps.monthlyWorkspaceCap?.maxCostUSD, 5)
        XCTAssertNil(caps.window(of: caps.policies[0]))
    }

    func testApprovalPreviewIsLeftOutWhenItOnlyRepeatsTheCommand() throws {
        func preview(_ summary: String, command: String = "make report --week 51") throws -> String? {
            let sample = WorkSamples.approval(["command_summary": summary, "command": command])
            return try JSONDecoder().decode(Approval.self, from: JSONSerialization.data(withJSONObject: sample)).preview
        }
        XCTAssertEqual(try preview(" Write the weekly report "), "Write the weekly report")
        XCTAssertEqual(try preview("Write the weekly…"), "Write the weekly…")
        XCTAssertEqual(try preview("make report", command: ""), "make report")
        for repeated in ["make report --week 51", " make report\n", "make report --we…", "make report ...", "…", " ", ""] {
            XCTAssertNil(try preview(repeated), repeated)
        }
    }

    func testFeatureFlagChangeSendsAnExplicitNull() throws {
        func body(_ value: Bool?) throws -> String {
            String(decoding: try JSONEncoder().encode(WorkspaceFeatureFlagChange(enabled: value)), as: UTF8.self)
        }
        XCTAssertEqual(try body(true), #"{"enabled":true}"#)
        XCTAssertEqual(try body(false), #"{"enabled":false}"#)
        XCTAssertEqual(try body(nil), #"{"enabled":null}"#)
    }

    func testErrorReasonIsKept() throws {
        let envelope: RelayErrorEnvelope = try decodeJSON(#"{"error":{"code":"interaction_forbidden","message":"No","details":{"reason":"not_asked"}}}"#)
        XCTAssertEqual(envelope.error.reason, "not_asked")
        let bare: RelayErrorEnvelope = try decodeJSON(#"{"error":{"code":"x","message":"No","details":"text"}}"#)
        XCTAssertNil(bare.error.reason)
    }
}
