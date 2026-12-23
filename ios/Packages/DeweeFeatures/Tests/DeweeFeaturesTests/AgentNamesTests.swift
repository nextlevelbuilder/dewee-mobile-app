import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

@MainActor
final class AgentNamesTests: XCTestCase {
    private let agents = "GET ws1/agents"

    private func answer(_ rows: [(String, String, String)]) -> [String: Any] {
        ["super_agent_key": "mia", "agents": rows.map { row -> [String: Any] in
            ["id": row.0, "key": row.1, "name": row.2, "status": "active", "model": "", "provider": "", "is_super": false]
        }]
    }

    func testAnAgentIsNamedByItsIDOrItsKey() async throws {
        let transport = QueuedTransport()
        transport.on(agents, .json(200, answer([("a1", "mia", "Mia"), ("a2", "bo", "  ")])))
        let names = AgentNames(try workspace(transport))
        XCTAssertNil(names.name(of: "a1"), "nothing is read yet")

        await names.readIfNeeded()
        await names.readIfNeeded()
        XCTAssertEqual(names.name(of: "a1"), "Mia")
        XCTAssertEqual(names.name(of: "mia"), "Mia")
        XCTAssertNil(names.name(of: "a2"), "a blank name is no name")
        XCTAssertNil(names.name(of: "a3"))
        XCTAssertNil(names.name(of: ""))
        names.close()
        XCTAssertNil(names.name(of: "a1"), "nothing of a closed workspace stays")
    }

    func testAFailedReadLeavesTheNamesOut() async throws {
        let transport = QueuedTransport()
        transport.on(agents, .json(403, ["error": ["code": "forbidden", "message": ""]]))
        let names = AgentNames(try workspace(transport))
        await names.readIfNeeded()
        XCTAssertNil(names.name(of: "a1"))
    }
}
