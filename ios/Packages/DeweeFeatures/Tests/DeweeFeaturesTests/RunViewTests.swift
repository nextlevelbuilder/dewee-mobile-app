import DeweeCore
import DeweeFeatures
import XCTest

final class RunViewTests: XCTestCase {
    private func item(_ sequence: Int, _ type: String, _ status: String? = nil, tool: String? = nil) -> RunTimelineItem {
        RunTimelineItem(
            id: "i\(sequence)", sequence: sequence, type: type, status: status, toolName: tool,
            createdAt: RelayTime(Date(timeIntervalSince1970: Double(sequence))))
    }

    private func view(_ items: [RunTimelineItem], hasMore: Bool = false) -> RunView {
        RunView(RunTimeline(runID: "run-1", items: items, hasMore: hasMore))
    }

    func testOnlyATraceIDOfTheRightShapeIsKept() throws {
        func trace(_ value: String) throws -> String? {
            let json = #"{"run_id": "r", "items": [], "has_more": false\#(value)}"#
            return RunView(try JSONDecoder().decode(RunTimeline.self, from: Data(json.utf8))).traceID
        }
        let id = "7B0F7A34-52C1-4B8E-9D55-0C1F6F2A9D10"
        XCTAssertEqual(try trace(#", "trace_id": "\#(id)""#), id.lowercased())
        XCTAssertNil(try trace(""))
        XCTAssertNil(try trace(#", "trace_id": "../x""#))
        XCTAssertNil(try trace(#", "trace_id": 7"#))
    }

    func testResultJoinsTheEarliestWaitingCallOfItsTool() {
        let run = view([
            item(5, "tool.result", "failed", tool: "search"), item(1, "run.status", "running"),
            item(2, "tool.call", tool: "search"), item(3, "tool.call", tool: "search"), item(4, "tool.call", tool: "read"),
            item(6, "tool.result", "completed", tool: "write"),
        ])
        XCTAssertEqual(run.state, .running)
        XCTAssertEqual(run.steps.map(\.id), ["i2", "i3", "i4", "i6"])
        XCTAssertEqual(run.steps.map(\.state), [.failed, .current, .current, .done])
        XCTAssertEqual(run.steps[0].endedAt, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(run.steps[0].title, "search")
        XCTAssertNil(run.steps[1].endedAt)
    }

    func testFinishedRunClosesOpenSteps() {
        let ends: [(String, RunState, RunStep.State)] = [
            ("completed", .completed, .done), ("failed", .failed, .failed), ("cancelled", .cancelled, .stopped),
        ]
        for (status, state, closed) in ends {
            let run = view([item(1, "tool.call", tool: "a"), item(2, "note"), item(3, "run.status", status)], hasMore: true)
            XCTAssertEqual(run.state, state)
            XCTAssertEqual(run.steps.map(\.state), [closed, .done])
            XCTAssertEqual(run.steps.map(\.closedByRun), [true, false])
        }
    }

    func testPartlyReadRunIsUnknown() {
        let run = view([item(1, "run.status", "running"), item(2, "tool.call", tool: "a")], hasMore: true)
        XCTAssertEqual(run.state, .unknown)
        XCTAssertEqual(run.steps.map(\.state), [.unknown])
    }

    func testNewRunStatusIsUnknown() {
        XCTAssertEqual(view([item(1, "run.status", "paused")]).state, .unknown)
        XCTAssertEqual(view([]).state, .unknown)
    }
}
