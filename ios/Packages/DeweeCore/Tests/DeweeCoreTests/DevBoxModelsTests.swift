import DeweeCore
import DeweeTestSupport
import XCTest

final class DevBoxModelsTests: XCTestCase {
    private struct Fixture<Body: Decodable>: Decodable { let body: Body }

    private func upstream<Body: Decodable>(_ name: String, as type: Body.Type = Body.self) throws -> Body {
        try JSONDecoder().decode(
            Fixture<Body>.self, from: ConformanceFixtures.data("fixtures/upstream/devboxes-\(name).json")).body
    }

    func testListsAreReadWholeAndSayWhetherTheyAreComplete() throws {
        let list: DevBoxList = try upstream("list-ok")
        XCTAssertEqual(list.devboxes.map(\.state), [.sleeping, .ready])
        XCTAssertEqual(list.devboxes.map(\.canControl), [false, false])
        XCTAssertNil(list.devboxes[0].revision)
        XCTAssertFalse(list.truncated)
        let truncated: DevBoxList = try upstream("list-truncated")
        XCTAssertEqual(truncated.devboxes.map(\.state), [.unknown])
        XCTAssertTrue(truncated.truncated)
        XCTAssertThrowsError(try upstream("list-reject-no-truncated", as: DevBoxList.self))
    }

    func testControlIsReadOnlyFromABoolean() throws {
        let plain: DevBoxEnvelope = try upstream("get-ok")
        XCTAssertFalse(plain.devbox.canControl)
        let controlled: DevBoxEnvelope = try upstream("get-control-ok")
        XCTAssertTrue(controlled.devbox.canControl)
        XCTAssertNotNil(controlled.devbox.revision)
        XCTAssertThrowsError(try JSONDecoder().decode(
            DevBoxEnvelope.self,
            from: ConformanceFixtures.data("fixtures/http/devboxes-get-reject-can-control-not-boolean.json")))
    }

    func testTasksKeepIdentifiersOnly() throws {
        let list: DevBoxTaskList = try upstream("tasks-ok")
        XCTAssertEqual(list.tasks.map(\.state), [.queued, .succeeded])
        XCTAssertEqual(list.tasks.map(\.runtime), [.codex, .claude])
        XCTAssertNil(list.tasks[0].startedAt)
        XCTAssertNotNil(list.tasks[1].finishedAt?.date)
        XCTAssertThrowsError(try upstream("tasks-reject-free-text-state", as: DevBoxTaskList.self))
    }

    func testControlResultsAndRequests() throws {
        let woken: DevBoxControlResult = try upstream("control-wake-accepted")
        XCTAssertEqual(woken.devbox.state, .provisioning)
        XCTAssertNil(woken.checksWaiting)
        let asleep: DevBoxControlResult = try upstream("control-sleep-ok")
        XCTAssertEqual(asleep.checksWaiting, true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(
            String(decoding: try encoder.encode(DevBoxControlRequest(revision: "r1")), as: UTF8.self),
            #"{"revision":"r1"}"#)
        XCTAssertEqual(
            String(decoding: try encoder.encode(DevBoxControlRequest(revision: "r1", interruptTasks: true)), as: UTF8.self),
            #"{"interrupt_tasks":true,"revision":"r1"}"#)
    }
}
