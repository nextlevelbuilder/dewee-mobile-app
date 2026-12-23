@testable import DeweeFeatures
import DeweeCore
import DeweeNetworking
import Foundation
import XCTest

/// What a chat still does once its workspace closed (sign-out, workspace switch), and what an upload
/// of an earlier message may still change.
final class ChatClosingTests: ChatRuleTestCase {
    private func file() -> ChatDraftAttachment {
        ChatDraftAttachment(fileName: "plan.pdf", mimeType: "application/pdf", data: Data([1, 2, 3]))
    }

    func testAClosedChatNeverWritesADraftAgain() async throws {
        let store = try await chatStore()
        let chat = try await openChat(store)
        chat.draft = "Before"
        store.close()
        XCTAssertEqual(drafts.keys(withPrefix: "").count, 1, "a workspace switch keeps the draft")

        // Sign-out removes every draft; a field that still holds the old text writes once more.
        ChatStore.removeAllDrafts(drafts)
        chat.draft = "Private text"
        chat.stage("Private suggestion")
        chat.quote(ChatMessage(id: "m1", role: .assistant, content: "Private answer", delivery: .stored))
        XCTAssertEqual(drafts.keys(withPrefix: ""), [], "nothing typed under the ended sign-in is stored")
    }

    func testAClosedChatTakesNoFilesAndSendsNothing() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.draft = "Read this"
        store.close()
        let calls = transport.requests(to: "").count
        chat.attach([file()])
        chat.reportAttachmentProblems([ChatAttachmentProblem(kind: .empty, fileName: "a")])
        XCTAssertTrue(chat.attachments.isEmpty, "a photo read after closing is dropped")
        XCTAssertTrue(chat.attachmentProblems.isEmpty)
        XCTAssertFalse(chat.canSend)
        chat.send()
        chat.allowAIAndSend()
        try await settle()
        XCTAssertEqual(transport.requests(to: "").count, calls)
        XCTAssertEqual(transport.openedStreams, 0)
        XCTAssertNil(store.newConversation(), "a closed store starts no chat")
    }

    func testAnUploadThatWasStoppedNeverEndsTheNextReply() async throws {
        let store = try await chatStore(attachments: true)
        let chat = try await openChat(store)
        chat.attach([file()])
        chat.draft = "Read this"
        // Stopped before its first step, then something else is sent and the consent withdrawn.
        chat.send()
        chat.stop()
        chat.attachments.forEach { chat.removeAttachment($0.id) }
        chat.draft = "Something else"
        chat.send()
        consent.setAllowed(false, workspaceID: "ws_synthetic_0001")
        try await until("stream") { self.transport.openedStreams == 1 }
        try await settle()
        XCTAssertEqual(chat.phase, .streaming)
        chat.shutdown()
    }
}
