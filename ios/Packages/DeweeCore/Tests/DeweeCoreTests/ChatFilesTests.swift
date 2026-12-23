import DeweeCore
import XCTest

final class ChatFilesTests: XCTestCase {
    private let path = "/v1/files/~ref/abc123/B%C3%A1o%20c%C3%A1o.pdf"

    func testFileNamesCannotNameAnotherPlaceOrHideTheirEnding() {
        XCTAssertEqual(ChatFileSafety.fileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(ChatFileSafety.fileName("C:\\Users\\a\\report.pdf"), "report.pdf")
        XCTAssertEqual(ChatFileSafety.fileName(".."), "file")
        XCTAssertEqual(ChatFileSafety.fileName(" \u{0}\u{7F} "), "file")
        XCTAssertEqual(ChatFileSafety.fileName("invoice\u{202E}fdp.exe"), "invoicefdp.exe")
        XCTAssertEqual(ChatFileSafety.fileName("Báo cáo tháng 5.xlsx"), "Báo cáo tháng 5.xlsx")
        XCTAssertEqual(ChatFileSafety.fileName("👨‍👩‍👧.png"), "👨‍👩‍👧.png", "joiners inside an emoji are kept")
        XCTAssertEqual(ChatFileSafety.shownFileName("folder/.."), "")
    }

    func testALongNameKeepsItsEndingAndWholeCharacters() {
        let name = ChatFileSafety.fileName(String(repeating: "👨‍👩‍👧", count: 60) + ".jpeg")
        XCTAssertLessThanOrEqual(name.utf16.count, 255)
        XCTAssertTrue(name.hasSuffix(".jpeg"))
        XCTAssertTrue(name.dropLast(5).allSatisfy { $0 == "👨‍👩‍👧" })
    }

    func testOnlyTheRelaysOwnFilePathsAreOpened() {
        XCTAssertTrue(ChatFileSafety.isAgentFilePath(path))
        for refused in [
            "https://example.test/v1/files/a", "/v1/media/a", "/v1/files/", "/v1/files/../secrets", "/v1/files/a//b",
            "/v1/files/a%2Fb", "/v1/files/%2e%2e/b", "/v1/files/a%", "/v1/files/a%zz", "/v1/files/a?ft=x", "/v1/files/a#b",
            "/v1/files/a b", "/v1/files/a\\b", "/v1/files/a%0Ab", "/v1/files/%FF",
            "/v1/files/" + String(repeating: "a", count: 1024),
        ] {
            XCTAssertFalse(ChatFileSafety.isAgentFilePath(refused), refused)
        }
    }

    func testAContentTypeThatCanRunIsNeverKept() {
        XCTAssertEqual(ChatFileSafety.contentType("image/PNG; charset=binary"), "image/png")
        XCTAssertEqual(ChatFileSafety.contentType("text/html"), "application/octet-stream")
        XCTAssertEqual(ChatFileSafety.contentType("image/svg+xml"), "application/octet-stream")
        XCTAssertEqual(ChatFileSafety.contentType(nil), "application/octet-stream")
    }

    func testAnImageMustLookLikeItsType() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
        XCTAssertTrue(ChatFileContent(data: png, fileName: "a.png", contentType: "image/png").isDisplayableImage)
        XCTAssertFalse(ChatFileContent(data: Data("<svg".utf8), fileName: "a.png", contentType: "image/png").isDisplayableImage)
        XCTAssertFalse(ChatFileContent(data: png, fileName: "a.pdf", contentType: "application/pdf").isDisplayableImage)
    }

    func testDispositionNames() {
        XCTAssertEqual(ChatFileSafety.dispositionFileName("attachment; filename=\"x.pdf\"; filename*=UTF-8''B%C3%A1o%20c%C3%A1o.pdf"), "Báo cáo.pdf")
        XCTAssertEqual(ChatFileSafety.dispositionFileName("attachment; filename=\"a;\\\"b.txt\""), "a;\"b.txt")
        XCTAssertEqual(ChatFileSafety.dispositionFileName("attachment; filename*=UTF-8''..%2F..%2Fetc%2Fpasswd"), "passwd")
        XCTAssertNil(ChatFileSafety.dispositionFileName("inline"))
        XCTAssertNil(ChatFileSafety.dispositionFileName(nil))
    }

    func testHistoryCarriesFilesOfRepliesAndAttachmentsOfMessages() throws {
        let page: ChatHistoryPage = try decodeJSON("""
        {"session_key":"k","cursor":"0","next_cursor":"2","reset":false,"messages":[
          {"id":"m0","role":"user","content":"See","created_at":"",
           "attachments":[{"mime_type":"image/png","kind":"image","filename":"a/b.png","size":3},{"kind":"image"}],
           "media_refs":[{"path":"\(path)","filename":"x","mime_type":"text/plain","kind":"document"}]},
          {"id":"m1","role":"assistant","content":"Done","created_at":"",
           "media_refs":[{"path":"\(path)","filename":"r.pdf","mime_type":"application/pdf","kind":"hologram"},
                         {"path":"/etc/passwd","filename":"x","mime_type":"text/plain","kind":"document"}]}]}
        """)
        XCTAssertEqual(page.messages[0].attachments.map(\.fileName), ["b.png"], "an unreadable entry is left out alone")
        XCTAssertTrue(page.messages[0].files.isEmpty, "only a reply delivers files")
        XCTAssertEqual(page.messages[1].files.map(\.path), [path])
        XCTAssertEqual(page.messages[1].files.first?.kind, .document, "a kind new to the app follows the content type")
        var transcript = ChatTranscript()
        transcript.applyHistory(page)
        XCTAssertEqual(transcript.messages[1].files.count, 1)
        XCTAssertEqual(transcript.messages[0].attachments.count, 1)
    }

    func testAFinishedReplyBringsItsFiles() {
        let data = "{\"message\":{\"content\":\"Here\"},\"media\":[{\"path\":\"\(path)\",\"filename\":\"r.pdf\",\"mime_type\":\"application/pdf\",\"kind\":\"document\",\"size\":9}]}"
        let update = ChatStreamUpdate(frame: SSEFrame(event: "message.completed", data: data))
        XCTAssertEqual(update.event, .messageCompleted(content: "Here"))
        XCTAssertEqual(update.files.first?.size, 9)
        var transcript = ChatTranscript()
        transcript.beginTurn("Make it", attachments: [ChatAttachment(fileName: "in.csv", mimeType: "text/csv", kind: .document)])
        transcript.apply(update)
        XCTAssertEqual(transcript.messages.last?.files, update.files)
        XCTAssertEqual(transcript.messages.first?.attachments.first?.fileName, "in.csv")
    }

    func testTurnBodyCarriesUploadsOnlyWhenThereAreSome() throws {
        let upload = ChatMediaUpload(path: "media/1", fileName: "a.png", mimeType: "image/png")
        let turn = ChatTurnRequest(message: "Hi", sessionKey: nil, agentKey: "sales", media: [upload])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        XCTAssertEqual(
            String(decoding: try encoder.encode(turn), as: UTF8.self),
            #"{"agent_key":"sales","media":[{"filename":"a.png","mime_type":"image/png","path":"media/1"}],"message":"Hi"}"#
        )
        XCTAssertEqual(String(decoding: try encoder.encode(ChatTurnRequest(message: "Hi", sessionKey: nil)), as: UTF8.self), #"{"message":"Hi"}"#)
        XCTAssertTrue(turn.isSendable)
        XCTAssertFalse(ChatTurnRequest(message: "Hi", sessionKey: nil, agentKey: "Sales!").isSendable)
        XCTAssertFalse(ChatTurnRequest(message: "Hi", sessionKey: nil, media: Array(repeating: upload, count: 11)).isSendable)
    }
}

func decodeJSON<T: Decodable>(_ text: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(text.utf8))
}
