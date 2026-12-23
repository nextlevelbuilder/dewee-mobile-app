@testable import Dewee
import DeweeFeatures
import XCTest

/// The App Store screenshots: real screens with the made-up workspace, in the order of the listing.
/// Only what works today, and no command to run. Run by `scripts/render-screens.sh`;
/// docs/store/screenshots.md has the sizes.
@MainActor
final class StoreScreenshotTests: XCTestCase {
    private typealias Sample = SampleWorkspace

    /// The status bar of a store screenshot says 9:41; in this zone the times in the app agree with it.
    private static var statusBarTimeZone: TimeZone {
        let day = 86_400
        let minuteNow = Int(Date().timeIntervalSince1970) % day / 60 * 60
        let ahead = ((9 * 60 + 41) * 60 - minuteNow + day) % day
        return TimeZone(secondsFromGMT: ahead > day / 2 ? ahead - day : ahead) ?? .current
    }

    private func take(
        _ name: String, setUp: (Stage) -> Void = { _ in }, _ act: (Stage) async throws -> Void
    ) async throws {
        _ = try Stage.renderDirectory()
        let zone = Self.statusBarTimeZone
        let ownZone = NSTimeZone.default
        NSTimeZone.default = zone
        defer { NSTimeZone.default = ownZone }
        let stage = try await Stage(turnsPad: false, timeZone: zone, setUp: setUp)
        defer { stage.close() }
        try await act(stage)
        try await stage.picture(name)
        XCTAssertEqual(stage.relay.unknownRequests, [], "\(name): the sample has no answer for these")
    }

    func testAnswer() async throws {
        try await take("1-answer") { stage in
            _ = try await stage.openChat()
            try await Task.sleep(for: .milliseconds(800))
        }
    }

    func testRequest() async throws {
        try await take("2-request") { stage in
            stage.navigator.selection = .inbox
            try await stage.see(stage.sample.noticeSummary)
            stage.show(.work(.interaction(id: Sample.notice)))
            try await stage.see("What it would do")
        }
    }

    func testTasks() async throws {
        try await take("3-tasks") { stage in
            stage.navigator.selection = .tasks
            try await stage.see(stage.sample.runningTaskSubject)
            // A wide window shows the list and a task side by side.
            guard Stage.isPad else { return }
            stage.show(.app(.task(id: Sample.runningTask)))
            try await stage.see("Stop task")
        }
    }

    func testSteps() async throws {
        try await take("4-steps") { stage in
            stage.show(.app(.task(id: Sample.runningTask)))
            stage.navigator.open(.run(id: Sample.run))
            try await stage.see("Run")
        }
    }

    func testUsage() async throws {
        // Beside it a wide window shows the account, which says nothing to a new person.
        try XCTSkipIf(Stage.isPad, "The usage picture is for the phone")
        try await take("5-usage") { stage in
            stage.show(.more(.entry(.usage)))
            // The names of the agents arrive after the numbers.
            try await stage.find(stage.sample.bookkeeper)
        }
    }

    func testReplyingInTheDark() async throws {
        try await take("6-replying-dark", setUp: { stage in
            let sample = stage.sample
            stage.host.overrideUserInterfaceStyle = .dark
            stage.relay.on("POST chat/stream") { _ in sample.reply(sample.unfinishedAnswer, end: .open) }
        }) { stage in
            let conversation = try await stage.openChat()
            conversation.draft = stage.sample.askedInChat
            conversation.send()
            try await stage.see(stage.sample.unfinishedAnswer)
        }
    }
}
