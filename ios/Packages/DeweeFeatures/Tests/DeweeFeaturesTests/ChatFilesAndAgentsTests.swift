@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

final class ChatAttachmentTests: ChatRuleTestCase {
    private func file(_ name: String = "plan.pdf", _ bytes: Int = 4) -> ChatDraftAttachment {
        ChatDraftAttachment(fileName: name, mimeType: "application/pdf", data: Data(repeating: 1, count: bytes))
    }

    private func uploaded(_ path: String) {
        transport.reply("chat/media", status: 201, json: #"{"path":"\#(path)","filename":"plan.pdf","mime_type":"application/pdf"}"#)
    }

    private var uploads: Int { transport.requests(to: "chat/media").count }

    func testBoundsAreTheServersBounds() {
        var tray = ChatAttachmentTray()
        XCTAssertEqual(tray.add([file("empty.txt", 0)]).map(\.kind), [.empty])
        XCTAssertEqual(tray.add([file("big.pdf", ChatFileSafety.maxUploadBytes + 1)]).map(\.kind), [.tooLarge])
        XCTAssertEqual(tray.add([file("edge.pdf", ChatFileSafety.maxUploadBytes)]), [])
        XCTAssertEqual(tray.add((0..<12).map { file("\($0).pdf") }).map(\.kind), [.tooMany], "said once")
        XCTAssertEqual(tray.files.count, 10)
        XCTAssertEqual(tray.room, 0)
    }

    func testOnlyARelayReferenceOpensAnAttachmentAgain() throws {
        func attachment(_ path: String) throws -> ChatAttachment {
            let json = #"{"filename":"plan.pdf","mime_type":"application/pdf","kind":"document"\#(path)}"#
            return try JSONDecoder().decode(ChatAttachment.self, from: Data(json.utf8))
        }
        let kept = try attachment(#","path":"/v1/files/~ref/abc""#)
        XCTAssertEqual(kept.file?.path, "/v1/files/~ref/abc")
        XCTAssertEqual(kept.file?.fileName, "plan.pdf")
        for other in ["", #","path":"https://example.invalid/x""#, #","path":"/v1/files/../x""#, #","path":3"#] {
            XCTAssertNil(try attachment(other).file, other)
        }
    }

    func testOwnAttachmentsNeedTheFilesAndTheChild() async throws {
        let neither = try await chatStore(files: true)
        XCTAssertFalse(neither.files.opensOwnAttachments)
        let noFiles = try await chatStore(ownAttachments: true)
        XCTAssertFalse(noFiles.files.opensOwnAttachments)
        let both = try await chatStore(files: true, ownAttachments: true)
        XCTAssertTrue(both.files.opensOwnAttachments)
    }

    func testFilesNeedAServerThatTakesThem() async throws {
        let store = try await chatStore(attachments: false)
        let chat = try await openChat(store)
        XCTAssertEqual(chat.attachmentRoom, 0)
        chat.attach([file()])
        XCTAssertTrue(chat.attachments.isEmpty)
        XCTAssertEqual(chat.attachmentProblems.map(\.kind), [.unsupported])
    }

    func testFilesGoUpOnlyOnSendAndTravelWithTheMessage() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file("../../plan.pdf"), file("b.pdf")])
        XCTAssertEqual(chat.attachments.map(\.fileName), ["plan.pdf", "b.pdf"])
        XCTAssertFalse(chat.canSend, "a message needs words")
        chat.draft = "Read these"
        try await settle()
        XCTAssertEqual(uploads, 0)

        uploaded("up/1"); uploaded("up/2")
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        XCTAssertEqual(uploads, 2)
        let sent = try body(XCTUnwrap(transport.requests(to: "chat/stream").first))
        XCTAssertEqual((sent["media"] as? [[String: Any]])?.compactMap { $0["path"] as? String }, ["up/1", "up/2"])
        XCTAssertEqual(chat.draft, "")
        XCTAssertTrue(chat.attachments.isEmpty)
        XCTAssertEqual(chat.transcript.messages.first?.attachments.count, 2)
        chat.shutdown()
    }

    func testNothingGoesUpWithoutConsent() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        consent.setAllowed(false, workspaceID: "ws_synthetic_0001")
        chat.attach([file()])
        chat.draft = "Read this"
        chat.send()
        try await settle()
        XCTAssertEqual(uploads, 0)
        XCTAssertEqual(chat.phase, .idle)
        XCTAssertEqual(chat.attachments.count, 1)
    }

    func testAFailedUploadKeepsEverythingAndResumesWithTheRest() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file("a.pdf"), file("b.pdf")])
        chat.draft = "Read these"
        uploaded("up/a")
        transport.reply("chat/media", status: 415, json: #"{"error":{"code":"media_type_refused","message":"Synthetic."}}"#)
        chat.send()
        try await until("a problem") { !chat.attachmentProblems.isEmpty }
        XCTAssertEqual(chat.attachmentProblems.map(\.kind), [.typeRefused])
        XCTAssertEqual(chat.attachmentProblems.first?.fileName, "b.pdf")
        XCTAssertNotNil(chat.attachmentProblems.first?.requestID)
        XCTAssertEqual(chat.phase, .idle)
        XCTAssertEqual(chat.draft, "Read these")
        XCTAssertEqual(chat.attachments.count, 2)
        XCTAssertEqual(transport.openedStreams, 0, "no message goes out without its files")

        uploaded("up/b")
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        XCTAssertEqual(uploads, 3, "the file that was up is not sent twice")
        chat.shutdown()
    }

    func testStoppingAnUploadSendsNothing() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file()])
        chat.draft = "Read this"
        transport.hold("chat/media")
        uploaded("up/1")
        chat.send()
        try await until("held") { self.transport.heldCount == 1 }
        XCTAssertEqual(chat.phase, .uploading)
        chat.stop()
        transport.release()
        try await settle()
        XCTAssertEqual(chat.phase, .idle)
        XCTAssertEqual(transport.openedStreams, 0)
        XCTAssertTrue(transport.requests(to: "chat/abort").isEmpty)
        XCTAssertEqual(chat.draft, "Read this")
        XCTAssertEqual(chat.attachments.count, 1)
    }

    func testARefusedMessageUploadsItsFilesAgain() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file()])
        chat.draft = "Read this"
        uploaded("up/first")
        transport.failNextStream(RelayError.server(status: 400, code: "invalid_request", message: "", retryAfterSeconds: nil, requestID: "r"))
        chat.send()
        try await until("refused") { chat.failure?.recovery == .resend("Read this") }
        uploaded("up/second")
        chat.retry()
        try await until("stream") { self.transport.openedStreams == 1 }
        let sent = try body(XCTUnwrap(transport.requests(to: "chat/stream").last))
        XCTAssertEqual((sent["media"] as? [[String: Any]])?.first?["path"] as? String, "up/second", "an upload serves one message")
        XCTAssertEqual(chat.transcript.messages.filter { $0.role == .user }.count, 1)
        chat.shutdown()
    }

    func testAMessageThatNeverLandedComesBackWithItsFiles() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file()])
        chat.draft = "Read this"
        uploaded("up/1")
        chat.send()
        try await until("stream") { self.transport.openedStreams == 1 }
        transport.finish(0)
        try await until("unknown") { chat.failure != nil }
        chat.draft = "And another thing"
        transport.reply("chat/history", json: Self.empty)
        chat.retry()
        try await until("handed back") { chat.waitingMessages.map(\.text) == ["Read this"] }
        XCTAssertEqual(chat.draft, "And another thing", "what is being written stays as it is")
        XCTAssertTrue(chat.attachments.isEmpty)
        chat.useWaitingMessage(chat.waitingMessages[0].id)
        XCTAssertEqual(chat.draft, "Read this\n\nAnd another thing", "neither text is lost")
        XCTAssertEqual(chat.attachments.count, 1)
        XCTAssertEqual(transport.openedStreams, 1)
    }

    func testUploadProblemsAreToldApart() {
        func kind(_ status: Int, _ code: String) -> ChatAttachmentProblem.Kind {
            ChatAttachmentProblem(uploading: "a", RelayError.server(status: status, code: code, message: "", retryAfterSeconds: nil, requestID: "r")).kind
        }
        XCTAssertEqual(kind(413, "file_too_large"), .tooLarge)
        XCTAssertEqual(kind(403, "forbidden"), .refused)
        XCTAssertEqual(kind(429, "rate_limited"), .rateLimited)
        XCTAssertEqual(kind(500, "later_code"), .failed)
        XCTAssertEqual(ChatAttachmentProblem(uploading: "a", RelayError.transport(code: URLError.notConnectedToInternet.rawValue, requestID: "r")).kind, .offline)
    }
}

final class ChatAgentTests: ChatRuleTestCase {
    private static let agents = #"{"agents":[{"key":"writer","id":"2","name":"Writer","status":"active","model":"m","provider":"p","is_super":false},{"key":"Bad Key","id":"3","name":"Odd","status":"active","model":"m","provider":"p","is_super":false},{"key":"main","id":"1","name":"Main","status":"active","model":"m","provider":"p","is_super":true}],"super_agent_key":"main"}"#

    func testTheMainAgentComesFirstAndNeedsNoKey() async throws {
        let store = try await chatStore(agents: Self.agents)
        guard case .loaded(let choices) = store.agents else { return XCTFail("\(store.agents)") }
        XCTAssertEqual(choices.map(\.name), ["Main", "Writer"], "an agent no chat could name is left out")
        XCTAssertNil(choices[0].agentKey)
        XCTAssertEqual(store.agentName(of: try XCTUnwrap(store.newConversation(agentKey: "writer"))), "Writer")
    }

    func testChoosingAnAgentCarriesTheDraftAndNeverOverwrites() async throws {
        let store = try await chatStore(attachments: true, agents: Self.agents)
        let plain = try XCTUnwrap(store.newConversation())
        plain.draft = "Write a note"
        plain.attach([ChatDraftAttachment(fileName: "a.txt", mimeType: "text/plain", data: Data([1]))])
        let writer = try XCTUnwrap(store.chooseAgent("writer", for: plain))
        XCTAssertTrue(writer !== plain)
        XCTAssertEqual(writer.draft, "Write a note")
        XCTAssertEqual(writer.attachments.count, 1)
        XCTAssertEqual(plain.draft, "")

        let back = try XCTUnwrap(store.newConversation())
        back.draft = "Something else"
        XCTAssertTrue(store.chooseAgent(nil, for: writer) === back)
        XCTAssertEqual(back.draft, "Something else")
        XCTAssertEqual(writer.draft, "Write a note")
    }

    func testAStartedChatKeepsItsAgent() async throws {
        let store = try await chatStore(agents: Self.agents)
        let chat = try await openChat(store)
        XCTAssertTrue(store.chooseAgent("writer", for: chat) === chat)
    }

    func testAFailedListCanBeAskedForAgain() async throws {
        let store = try await chatStore()
        guard case .failed = store.agents else { return XCTFail("\(store.agents)") }
        transport.reply("/agents", json: Self.agents)
        await store.loadAgents()
        guard case .loaded = store.agents else { return XCTFail("\(store.agents)") }
    }
}

final class ChatFileOpenerTests: ChatRuleTestCase {
    private let file = ChatFileRef(path: "/v1/files/out/report.html", fileName: "report.html", mimeType: "text/html", kind: .document)!
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])

    func testAServerWithoutFilesIsNotAsked() async throws {
        let store = try await chatStore(files: false)
        store.files.open(file, sessionKey: "s")
        XCTAssertEqual(store.files.problems[file.path]?.kind, .unsupported)
        XCTAssertTrue(transport.requests(to: "files/open").isEmpty)
    }

    func testTextIsShownAsTextWhateverItsNameAndRemovedAfterwards() async throws {
        let store = try await chatStore(files: true)
        transport.reply("files/open", data: Data("<script>".utf8), contentType: "text/plain")
        store.files.open(file, sessionKey: sessionKey)
        XCTAssertEqual(store.files.openingPath, file.path)
        try await until("opened") { store.files.opened != nil }
        let opened = try XCTUnwrap(store.files.opened)
        XCTAssertTrue(opened.isPreviewable)
        XCTAssertEqual(opened.fileName, "report.html.txt")
        XCTAssertEqual(try Data(contentsOf: opened.url), Data("<script>".utf8))
        XCTAssertNil(store.files.openingPath)
        store.files.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.url.path))
        XCTAssertNil(store.files.opened)
    }

    func testClosingAPreviewRemovesTheCopyAndLeavesTheOtherKindAlone() async throws {
        let store = try await chatStore(files: true)
        transport.reply("files/open", data: Data("plain".utf8), contentType: "text/plain")
        store.files.open(file, sessionKey: sessionKey)
        try await until("opened") { store.files.opened != nil }
        let url = try XCTUnwrap(store.files.previewed)
        XCTAssertNil(store.files.handedOn)
        store.files.handedOn = nil
        XCTAssertEqual(store.files.previewed, url, "the sheet for other files closing leaves the preview open")
        store.files.previewed = nil
        XCTAssertNil(store.files.opened)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testOnlyPassiveTypesAreShown() {
        func content(_ data: Data, _ name: String, _ type: String) -> ChatFileContent {
            ChatFileContent(data: data, fileName: name, contentType: type)
        }
        XCTAssertTrue(ChatFileOpener.isPreviewable(content(Self.png, "a.png", "image/png")))
        XCTAssertFalse(ChatFileOpener.isPreviewable(content(Data("no".utf8), "a.png", "image/png")), "not a picture")
        XCTAssertFalse(ChatFileOpener.isPreviewable(content(Self.png, "a.svg", "application/octet-stream")))
        XCTAssertEqual(ChatFileOpener.previewName(content(Self.png, "a.PNG", "image/png")), "a.PNG")
        XCTAssertEqual(ChatFileOpener.previewName(content(Self.png, "page.html", "image/png")), "page.html.png")
        let long = ChatFileOpener.diskName(String(repeating: "ế", count: 200) + ".pdf")
        XCTAssertTrue(long.utf8.count <= 200 && long.hasSuffix(".pdf"))
    }

    func testRefusalsKeepTheRequestID() async throws {
        let store = try await chatStore(files: true)
        for (status, code, kind) in [(403, "forbidden", ChatFileProblem.Kind.denied), (404, "not_found", .gone), (413, "file_too_large", .tooLarge), (429, "rate_limited", .rateLimited)] {
            transport.reply("files/open", status: status, json: #"{"error":{"code":"\#(code)","message":"Synthetic."}}"#)
            store.files.open(file, sessionKey: sessionKey)
            try await until(code) { store.files.problems[self.file.path] != nil }
            XCTAssertEqual(store.files.problems[file.path]?.kind, kind)
            XCTAssertNotNil(store.files.problems[file.path]?.requestID)
        }
    }

    func testAFileThatArrivesAfterLeavingIsDropped() async throws {
        let store = try await chatStore(files: true)
        transport.hold("files/open")
        transport.reply("files/open", data: Data("late".utf8), contentType: "text/plain")
        store.files.open(file, sessionKey: sessionKey)
        try await until("held") { self.transport.heldCount == 1 }
        store.close()
        transport.release()
        try await settle()
        XCTAssertNil(store.files.opened)
        XCTAssertTrue(store.files.problems.isEmpty)
    }
}
