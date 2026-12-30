import DeweeCore
import DeweeTestSupport
import XCTest

/// The shared fixtures of spend cap edits, adding a document, private choices, run traces, one's own
/// attachments and the capability and server flags that offer them.
final class RelayWriteFixtureTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: ConformanceFixtures.data("fixtures/http/\(name).json"))
    }

    func testTheServerSaysWhichWritesItServes() throws {
        let meta = try decode(RelayMeta.self, "meta-all-supports")
        XCTAssertTrue(meta.supports.usageWrite)
        XCTAssertTrue(meta.supports.knowledgeWrite)
    }

    func testTheWriteChildrenAreReadAlsoBesideAForbiddenKnowledgeGroup() throws {
        let capabilities = try decode(WorkspaceCapabilities.self, "capabilities-write-children")
        XCTAssertEqual(capabilities.state(of: .usage, child: "caps_write"), .on)
        XCTAssertEqual(capabilities.state(of: .chat, child: "own_attachments"), .on)
        XCTAssertEqual(capabilities.documentCreate, .on)
        XCTAssertFalse(capabilities.state(of: .knowledge).isUsable)
    }

    func testACapWriteAnswersWithTheCap() throws {
        let written = try decode(UsageCapWriteResult.self, "usage-cap-written")
        XCTAssertEqual(written.policy.id, "00000000-0000-4000-8000-000000000041")
    }

    func testOnlyDeletedConfirmsARemoval() throws {
        XCTAssertEqual(try decode(UsageCapDeleteResult.self, "usage-cap-deleted").status, "deleted")
        XCTAssertThrowsError(try decode(UsageCapDeleteResult.self, "usage-cap-deleted-reject-other-status"))
    }

    func testAnAddedDocumentNeedsItsID() throws {
        let created = try decode(KnowledgeDocumentEnvelope.self, "knowledge-document-created")
        XCTAssertEqual(created.document.title, "Giờ mở cửa")
        XCTAssertThrowsError(try decode(KnowledgeDocumentEnvelope.self, "knowledge-document-reject-missing-id"))
    }

    func testAPrivateChoiceIsOfferedWholeOrNotAtAll() throws {
        let choice = try XCTUnwrap(try decode(InteractionCaseEnvelope.self, "interaction-choice").detail.choice)
        XCTAssertTrue(choice.multi)
        XCTAssertEqual(choice.options.map(\.label), ["Thân thiện", "Trang trọng"])
        XCTAssertNil(try decode(InteractionCaseEnvelope.self, "interaction-choice-reject-option-without-label").detail.choice)
    }

    func testARunNamesItsTrace() throws {
        let timeline = try decode(RunTimeline.self, "run-timeline-trace")
        XCTAssertEqual(timeline.traceID, "00000000-0000-4000-8000-000000000031")
    }

    func testOnesOwnAttachmentCarriesItsReference() throws {
        let page = try decode(ChatHistoryPage.self, "chat-history-own-attachment")
        let attachment = try XCTUnwrap(page.messages.first?.attachments.first)
        XCTAssertEqual(attachment.path, "/v1/files/~ref/synthetic-sealed-reference/attachment")
    }
}
