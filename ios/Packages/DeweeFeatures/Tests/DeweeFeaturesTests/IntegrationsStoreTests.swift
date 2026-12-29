import DeweeCore
import DeweeFeatures
import DeweeNetworking
import XCTest

@MainActor
final class IntegrationsStoreTests: XCTestCase {
    private let origin = URL(string: "https://app.example.invalid")

    private func connector(_ needsReconnect: Bool) -> [String: Any] {
        ["connector": ["id": "c1", "name": "Kho", "enabled": true, "status": "connected", "needs_reconnect": needsReconnect],
         "tools_reported": true]
    }

    private func context(_ transport: QueuedTransport, role: WorkspaceRole = .owner) throws -> WorkspaceContext {
        try workspace(transport, role: role, capabilities: WorkspaceCapabilities(contractVersion: "1", features: [
            "sources": .init(state: .on, children: ["google": .init(state: .on)]),
        ]))
    }

    func testReconnectOpensOnlyTheConsole() async throws {
        let transport = QueuedTransport()
        transport.on("GET connectors/c1", .json(200, connector(true)))
        transport.on(
            "POST connectors/c1/reconnect", .fail(.timedOut),
            .json(200, ["handoff_url": "https://app.example.invalid/x", "expires_at": "2026-12-29T10:00:00Z"]),
            .json(200, ["handoff_url": "https://elsewhere.example/x", "expires_at": "2026-12-29T10:00:00Z"]))
        let store = ConnectorStore(try context(transport), connectorID: "c1", consoleOrigin: origin)
        await store.read.refresh()
        let first = await store.reconnect()
        XCTAssertNil(first)
        let second = await store.reconnect()
        XCTAssertEqual(second?.host, "app.example.invalid")
        let third = await store.reconnect()
        XCTAssertNil(third)
        XCTAssertNotNil(store.problem)
        let keys = transport.requests("POST connectors/c1/reconnect").map { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys[0], keys[1], "an unclear request is repeated, not made anew")
        XCTAssertNotEqual(keys[1], keys[2])
    }

    func testReconnectIsNotOfferedWithoutAConsoleOrToAMember() async throws {
        let transport = QueuedTransport()
        transport.on("GET connectors/c1", .json(200, connector(true)))
        let noConsole = ConnectorStore(try context(transport), connectorID: "c1", consoleOrigin: nil)
        let member = ConnectorStore(try context(transport, role: .member), connectorID: "c1", consoleOrigin: origin)
        for store in [noConsole, member] {
            await store.read.refresh()
            XCTAssertFalse(store.mayReconnect(try XCTUnwrap(store.read.value)))
        }
    }

    func testLinksThatAreNotPlainHTTPSAreNeverOpened() {
        XCTAssertNil(HandoffLink.https("http://accounts.google.com/x"))
        XCTAssertNil(HandoffLink.https("https://user@accounts.google.com/x"))
        XCTAssertNil(HandoffLink.googleSignIn("https://accounts.google.com.evil.example/x"))
        XCTAssertNotNil(HandoffLink.googleSignIn("https://accounts.google.com/o/oauth2/v2/auth"))
    }

    func testASourceNameIsMadeFromTheTitle() {
        XCTAssertEqual(SourceName.from("Đơn hàng — Tháng 12!"), "don_hang_thang_12")
        XCTAssertNil(SourceName.from("  … "))
        XCTAssertEqual(SourceName.from(String(repeating: "a", count: 80))?.count, 64)
    }

    private var status: [String: Any] {
        ["connections": [["scope": "personal", "status": "connected", "products": ["sheets"]]],
         "enabled_products": ["sheets"], "connectable_products": ["sheets"],
         "handoff_available": true, "picker_available": true]
    }

    func testAPickedSheetIsReportedOnlyWhenTheServerSaysSo() async throws {
        let transport = QueuedTransport()
        transport.on("GET connectors/google", .json(200, status))
        transport.on("GET sources/bindings", .json(200, ["bindings": []]))
        transport.on("POST connectors/google/sheets/pick", .json(200, [
            "pick_id": "00000000-0000-4000-8000-000000000003", "picker_url": "https://gateway.example.invalid/p",
            "expires_at": "2026-12-29T10:00:00Z",
        ]))
        transport.on(
            "GET sheets/pick/00000000-0000-4000-8000-000000000003",
            .json(200, ["status": "pending"]), .json(200, ["status": "completed"]))
        let store = GoogleStore(try context(transport))
        await store.refresh()
        XCTAssertEqual(store.phase, .loaded)
        let url = await store.pickSheet(name: "ton_kho", layout: .stock)
        XCTAssertNotNil(url)
        await store.checkPick()
        XCTAssertEqual(store.pickResult, .waiting)
        await store.checkPick()
        XCTAssertEqual(store.pickResult, .added)
        XCTAssertEqual(transport.requests("POST connectors/google/sheets/pick")[0].jsonBody["preset"] as? String, "stock")
        store.close()
        XCTAssertNil(store.status)
    }

    func testConnectOpensOnlyGoogle() async throws {
        let transport = QueuedTransport()
        transport.on("GET connectors/google", .json(200, status))
        transport.on("GET sources/bindings", .json(200, ["bindings": []]))
        transport.on("POST connectors/google/connect", .json(200, ["authorization_url": "https://evil.example/x"]))
        let store = GoogleStore(try context(transport))
        await store.refresh()
        let url = await store.connect()
        XCTAssertNil(url)
        XCTAssertNotNil(store.problem)
    }

    func testActivityPagesAndFilters() async throws {
        let transport = QueuedTransport()
        transport.on(
            "GET ws1/activity",
            .json(200, ["rows": [["action": "a.one", "outcome": "succeeded"]], "next_cursor": "c1"]),
            .json(200, ["rows": [["action": "a.two", "outcome": "new"]], "unavailable_sources": [["name": "x"]]]),
            .json(200, ["rows": []]))
        let store = ActivityStore(try context(transport))
        await store.refresh()
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertEqual(store.rows.map(\.outcome), [.succeeded, .unknown])
        XCTAssertTrue(store.isIncomplete)
        XCTAssertFalse(store.hasMore)
        await store.show(.denied)
        XCTAssertEqual(store.rows, [])
        XCTAssertEqual(transport.requests("GET ws1/activity").last?.queryValue("outcome"), "denied")
    }
}
