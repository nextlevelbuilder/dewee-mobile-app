@testable import Dewee
import DeweeFeatures
import XCTest

/// Every screen of the app as a person meets it, one test for each state. A test saves its picture
/// before it reports a problem, so a screen that went wrong can still be looked at. Run by
/// `scripts/render-screens.sh`, once for each device, language and text size.
@MainActor
final class ScreenRenderTests: XCTestCase {
    private typealias Sample = SampleWorkspace

    /// Runs `act` on a fresh app and saves what is on screen after it.
    private func render(
        _ name: String, pages: Int = 1, signedIn: Bool = true, allowsAI: Bool = true, setUp: (Stage) -> Void = { _ in },
        _ act: (Stage) async throws -> Void
    ) async throws {
        _ = try Stage.renderDirectory()
        let stage = try await Stage(signedIn: signedIn, allowsAI: allowsAI, setUp: setUp)
        defer { stage.close() }
        do {
            try await act(stage)
        } catch {
            XCTFail("\(name): \(error)")
        }
        try await stage.picture(name, pages: pages)
        XCTAssertEqual(stage.relay.unknownRequests, [], "\(name): the sample has no answer for these")
    }

    // MARK: Before the workspace

    func testSignIn() async throws {
        try await render("sign-in", pages: 2, signedIn: false) { try await $0.see("Sign in") }
    }

    func testOffline() async throws {
        try await render("offline") { stage in
            stage.relay.isOffline = true
            let shell = try XCTUnwrap(stage.model.shell)
            await shell.load()
        }
    }

    func testOfflineWithContent() async throws {
        try await render("offline-with-content") { stage in
            stage.navigator.selection = .inbox
            try await stage.see(stage.sample.exportSummary)
            stage.relay.isOffline = true
            await stage.model.shell?.refresh()
        }
    }

    // MARK: Chats

    func testChats() async throws {
        try await render("chats") { try await $0.see($0.sample.titles[0]) }
    }

    func testWorkspaceMenu() async throws {
        try await render("workspace-menu") { stage in
            try await stage.see(stage.sample.titles[0])
            if try await !stage.openMenu("Switch workspace") { print("DEWEE-SCREENS the workspace menu did not open") }
        }
    }

    func testWorkspaceSwitched() async throws {
        try await render("workspace-switched") { stage in
            try await stage.see(stage.sample.titles[0])
            await stage.model.shell?.select(Sample.other)
            try await stage.see("No chats yet")
        }
    }

    func testNewChat() async throws {
        try await render("new-chat", pages: 2) { stage in
            try await stage.see(stage.sample.titles[0])
            stage.show(.app(.agent(key: "super-agent")))
        }
    }

    func testAIConsent() async throws {
        try await render("ai-consent", pages: 2, allowsAI: false) { stage in
            let conversation = try await stage.openChat()
            conversation.draft = stage.sample.askedInChat
            try await stage.wait("the composer") { conversation.canSend }
            try await stage.tap("Send")
            try await stage.see("Allow and send")
        }
    }

    func testConversation() async throws {
        try await render("conversation", pages: 3) { stage in
            _ = try await stage.openChat()
            try await Task.sleep(for: .milliseconds(800))
            stage.scrollToTop()
        }
    }

    func testReplying() async throws {
        try await render("replying", setUp: { stage in
            let sample = stage.sample
            stage.relay.on("POST chat/stream") { _ in sample.reply(sample.unfinishedAnswer, end: .open) }
        }) { stage in
            let conversation = try await stage.openChat()
            conversation.draft = stage.sample.askedInChat
            conversation.send()
            try await stage.see(stage.sample.unfinishedAnswer)
        }
    }

    func testAttachments() async throws {
        try await render("attachments") { stage in
            let conversation = try await stage.openChat()
            let photo = stage.sample.t("Shelf photo.jpg", "Ảnh kệ gỗ.jpg")
            let list = stage.sample.t("Price list for the summer fair.pdf", "Bảng giá cho hội chợ mùa hè.pdf")
            conversation.attach([
                ChatDraftAttachment(fileName: photo, mimeType: "image/jpeg", data: Data(count: 340_000)),
                ChatDraftAttachment(fileName: list, mimeType: "application/pdf", data: Data(count: 1_200_000)),
            ])
            conversation.reportAttachmentProblems([
                ChatAttachmentProblem(kind: .tooLarge, fileName: stage.sample.t("Workshop video.mov", "Video xưởng.mov")),
            ])
        }
    }

    func testSendFailed() async throws {
        try await render("send-failed", setUp: { $0.relay.on("POST chat/stream") { _ in .notSent } }) { stage in
            let conversation = try await stage.openChat()
            conversation.draft = stage.sample.askedInChat
            conversation.send()
            try await stage.wait("the failure", for: 20) { conversation.failure != nil }
        }
    }

    func testSendUnconfirmed() async throws {
        try await render("send-unconfirmed", setUp: { stage in
            stage.relay.on("POST chat/stream") { _ in .lost }
        }) { stage in
            let conversation = try await stage.openChat()
            stage.relay.on("POST chat/history") { _ in .lost }
            stage.relay.on("GET sessions/\(Sample.chat)/status") { _ in .lost }
            conversation.draft = stage.sample.askedInChat
            conversation.send()
            try await stage.wait("the failure", for: 30) { conversation.failure != nil }
        }
    }

    func testMessagesReturned() async throws {
        try await render("messages-returned", setUp: { $0.relay.on("POST chat/stream") { _ in .notSent } }) { stage in
            let sample = stage.sample
            let conversation = try await stage.openChat()
            let messages = [
                sample.askedInChat,
                sample.t("Send the summary to the shop inbox.", "Gửi bản tóm tắt vào hộp thư cửa hàng."),
            ]
            for message in messages {
                conversation.draft = message
                conversation.send()
                try await stage.wait("the failure", for: 20) { conversation.failure != nil }
                conversation.draft = sample.t("Which orders are still late?", "Đơn nào vẫn đang trễ?")
                conversation.dismissFailure()
            }
            try await stage.wait("both messages above the composer") {
                conversation.waitingMessages.map(\.text) == messages
            }
        }
    }

    // MARK: Inbox

    private func openApproval(_ stage: Stage, _ id: String = Sample.export) async throws -> ApprovalReview {
        stage.navigator.selection = .inbox
        try await stage.see(stage.sample.exportSummary)
        let review = try stage.open().store { InboxStore($0) }.review(approval: id)
        stage.show(.work(.approval(id: id)))
        try await stage.wait("the approval") { review.subject != nil && !review.isLoading }
        return review
    }

    func testInbox() async throws {
        try await render("inbox", pages: 2) { stage in
            stage.navigator.selection = .inbox
            try await stage.see(stage.sample.exportSummary)
        }
    }

    func testApproval() async throws {
        try await render("approval", pages: 4) { _ = try await self.openApproval($0) }
    }

    func testApproveQuestion() async throws {
        try await render("approve-question") { stage in
            _ = try await self.openApproval(stage)
            try await stage.tap("Approve")
            try await stage.see("Approve exactly this?")
        }
    }

    func testDenyWithReason() async throws {
        try await render("deny-reason", pages: 3) { stage in
            _ = try await self.openApproval(stage)
            try await stage.tap("Deny…")
            try await stage.see("Wrong target")
            try await stage.tap("Wrong target")
        }
    }

    func testDenied() async throws {
        try await render("approval-denied", pages: 2) { stage in
            let review = try await self.openApproval(stage)
            await review.decide(.deny(reason: stage.sample.t("Wrong target", "Sai đối tượng")))
        }
    }

    func testOwnRequest() async throws {
        try await render("approval-own-request", pages: 3) { _ = try await self.openApproval($0, Sample.publish) }
    }

    func testApprovalExpired() async throws {
        try await render("approval-expired", pages: 3) { stage in
            _ = try await self.openApproval(stage)
            stage.sample.approvals[0] = stage.sample.expired(stage.sample.approvals[0])
            let review = try stage.open().store { InboxStore($0) }.review(approval: Sample.export)
            await review.refresh()
        }
    }

    func testApprovalConflict() async throws {
        try await render("approval-conflict", pages: 2) { stage in
            let review = try await self.openApproval(stage)
            stage.sample.decideElsewhere(stage.relay)
            await review.decide(.approve)
        }
    }

    func testDecidedApprovals() async throws {
        try await render("decided-approvals") { stage in
            stage.navigator.selection = .inbox
            stage.show(.work(.decidedApprovals))
            try await stage.see("Recently decided")
        }
    }

    func testAgentRequest() async throws {
        try await render("agent-request", pages: 3) { stage in
            stage.show(.work(.interaction(id: Sample.notice)))
            try await stage.see(stage.sample.noticeSummary)
        }
    }

    func testQuestion() async throws {
        try await render("question", pages: 3) { stage in
            stage.show(.work(.interaction(id: Sample.question)))
            try await stage.see(stage.sample.consultation)
        }
    }

    // MARK: Tasks

    func testTasks() async throws {
        try await render("tasks", pages: 2) { stage in
            stage.navigator.selection = .tasks
            try await stage.see(stage.sample.runningTaskSubject)
        }
    }

    func testTask() async throws {
        try await render("task", pages: 3) { stage in
            stage.show(.app(.task(id: Sample.runningTask)))
            try await stage.see(stage.sample.runningTaskSubject)
        }
    }

    func testStopTask() async throws {
        try await render("task-stop") { stage in
            stage.show(.app(.task(id: Sample.runningTask)))
            try await stage.see(stage.sample.runningTaskSubject)
            try await stage.tap("Stop task")
            try await stage.see("Stop this task?")
        }
    }

    func testRun() async throws {
        try await render("run", pages: 3) { stage in
            stage.show(.app(.task(id: Sample.runningTask)))
            stage.navigator.open(.run(id: Sample.run))
            try await stage.see("Run")
        }
    }

    func testTeamTasks() async throws {
        try await render("team-tasks", pages: 2) { stage in
            stage.navigator.selection = .tasks
            stage.navigator.showsTeamTasks = true
            try await stage.see(stage.sample.teamTaskSubject)
        }
    }

    func testTeamTask() async throws {
        try await render("team-task", pages: 3) { stage in
            stage.navigator.showsTeamTasks = true
            stage.show(.work(.teamTask(team: Sample.team, id: Sample.teamTask)))
            try await stage.see(stage.sample.teamTaskSubject)
        }
    }

    func testFeatureClosed() async throws {
        try await render("feature-closed", setUp: { $0.sample.features["work"] = $0.sample.state("off") }) { stage in
            stage.navigator.selection = .tasks
        }
    }

    // MARK: More

    func testMore() async throws {
        try await render("more", pages: 3) { stage in
            stage.navigator.selection = .more
            try await stage.find("Privacy and AI")
        }
    }

    func testSearch() async throws {
        try await render("search", pages: 2) { stage in
            stage.show(.more(.entry(.search)))
            try await stage.see("Type at least 2 characters")
            try await stage.type(stage.sample.searchWord)
            let store = try stage.open().store { WorkspaceSearchStore($0) }
            try await stage.wait("the results") { store.phase == .found }
        }
    }

    func testKnowledge() async throws {
        try await render("knowledge") { stage in
            stage.show(.more(.entry(.knowledge)))
            try await stage.see(stage.sample.documentTitle)
        }
    }

    func testDocument() async throws {
        try await render("document", pages: 2) { stage in
            stage.show(.more(.entry(.knowledge)))
            try await stage.see(stage.sample.documentTitle)
            stage.navigator.path(in: .more).wrappedValue.append(.more(.document(id: Sample.document)))
            try await stage.see("Document")
        }
    }

    func testUsage() async throws {
        try await render("usage", pages: 4) { stage in
            stage.show(.more(.entry(.usage)))
            try await Task.sleep(for: .seconds(1))
        }
    }

    func testDevices() async throws {
        try await render("devices", pages: 3) { stage in
            stage.show(.more(.entry(.devices)))
            try await stage.see(stage.sample.browserName)
        }
    }

    func testRemoveDevice() async throws {
        try await render("device-remove") { stage in
            stage.show(.more(.entry(.devices)))
            try await stage.see(stage.sample.browserName)
            try stage.open().store { DevicesStore($0) }.ask(.device(Sample.browser), name: stage.sample.browserName)
            try await stage.see("Keep device")
        }
    }

    func testAgents() async throws {
        try await render("agents") { stage in
            stage.show(.more(.entry(.agents)))
            try await stage.see(stage.sample.bookkeeper)
        }
    }

    func testConnectors() async throws {
        try await render("connectors", pages: 2) { stage in
            stage.show(.more(.entry(.connectors)))
            try await stage.see(stage.sample.t("Shop mailbox", "Hộp thư cửa hàng"))
        }
    }

    func testFeatures() async throws {
        try await render("features", pages: 2) { stage in
            stage.show(.more(.entry(.features)))
            let store = try stage.open().store { FeatureControlsStore($0) }
            try await stage.wait("the features") { store.phase == .loaded }
        }
    }

    func testFeature() async throws {
        try await render("feature", pages: 2) { stage in
            stage.show(.more(.entry(.features)))
            let store = try stage.open().store { FeatureControlsStore($0) }
            try await stage.wait("the features") { store.phase == .loaded }
            let flag = try XCTUnwrap(store.flags.first)
            stage.navigator.path(in: .more).wrappedValue.append(.more(.feature(id: flag.id)))
            try await stage.see("Feature")
        }
    }

    func testPrivacy() async throws {
        try await render("privacy", pages: 4) { stage in
            stage.show(.more(.privacy))
            try await stage.see("Privacy and AI")
        }
    }

    func testSupport() async throws {
        try await render("support", pages: 2) { stage in
            stage.show(.more(.support))
            try await stage.see("Help and support")
        }
    }

    func testAbout() async throws {
        try await render("about") { stage in
            stage.show(.more(.about))
            try await stage.see("About Dewee")
        }
    }

    func testAccountDeletion() async throws {
        try await render("account-deletion", pages: 5) { stage in
            stage.show(.more(.deleteAccount))
            try await stage.find(stage.sample.homeName)
        }
    }

    func testAccountDeletionBlocked() async throws {
        try await render("account-deletion-blocked", pages: 2, setUp: { $0.sample.blockDeletion() }) { stage in
            stage.show(.more(.deleteAccount))
            try await stage.find(stage.sample.homeName)
        }
    }
}

/// What is open stays open when an iPad window becomes narrow and wide again. Needs an iPad, so
/// `scripts/render-screens.sh` runs it there.
@MainActor
final class WidthClassTests: XCTestCase {
    func testAnOpenedItemStaysOpenWhenTheWindowChanges() async throws {
        _ = try Stage.renderDirectory()
        try XCTSkipUnless(Stage.isPad, "Only an iPad has both layouts")
        let stage = try await Stage()
        defer { stage.close() }
        let task = ShellStep.app(.task(id: SampleWorkspace.runningTask))
        let opened = [task, .app(.run(id: SampleWorkspace.run))]

        stage.navigator.selection = .tasks
        try await stage.see("Choose a task")
        try await stage.see(stage.sample.runningTaskSubject)
        stage.show(task)
        try await stage.see("Stop task")
        try await stage.picture("width-1-wide")

        stage.host.traitOverrides.horizontalSizeClass = .compact
        try await stage.see("Stop task")
        try await stage.picture("width-2-narrow")
        XCTAssertEqual(stage.navigator.selection, .tasks)
        XCTAssertEqual(stage.navigator.path(in: .tasks).wrappedValue, [task])

        stage.navigator.open(.run(id: SampleWorkspace.run))
        try await stage.see("Run")
        stage.host.traitOverrides.horizontalSizeClass = .regular
        try await stage.see(stage.sample.runningTaskSubject)
        try await stage.picture("width-3-wide-again")
        XCTAssertEqual(stage.navigator.selection, .tasks)
        XCTAssertEqual(stage.navigator.path(in: .tasks).wrappedValue, opened, "the run stays on top of its task")
    }
}
