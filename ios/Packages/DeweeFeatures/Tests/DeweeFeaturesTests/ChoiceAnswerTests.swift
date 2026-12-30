import DeweeCore
import DeweeFeatures
import DeweeNetworking
import DeweeTestSupport
import XCTest

/// Questions with set options, shaped like the relay's case detail.
@MainActor
final class ChoiceAnswerTests: XCTestCase {
    private let transport = RoutedTransport()
    private let route = "/interactions/\(WorkSamples.uuid)"

    private func choice(multi: Bool = true, ids: [String] = ["pro", "free"]) -> [String: Any] {
        [
            "title": "Pick a plan", "body": "Which one?", "multi": multi,
            "options": ids.map { ["id": $0, "label": $0.capitalized, "description": ""] },
        ]
    }

    private func question(_ choice: [String: Any]?, _ changes: [String: Any] = [:]) -> [String: Any] {
        var changes = changes
        changes["choice"] = choice
        return ["case": WorkSamples.interactionCase(
            ["kind": "consultation", "action_kind": "ui_action.choice"].merging(changes) { $1 })]
    }

    private func detail(_ choice: [String: Any]?, _ changes: [String: Any] = [:]) throws -> InteractionCaseDetail {
        try JSONDecoder().decode(
            InteractionCaseEnvelope.self, from: WorkSamples.json(question(choice, changes))
        ).detail
    }

    private func opened() async throws -> InteractionReview {
        let context = WorkspaceContext(
            workspaceID: "ws-1", userID: "user-1", role: .member,
            capabilities: WorkspaceCapabilities(contractVersion: "1", features: [:]),
            relay: RelayClient(
                configuration: try RelayConfiguration(
                    baseURL: URL(string: "https://relay.example.invalid/api/client/v1")!, clientID: ""),
                transport: transport),
            tokens: SyntheticTokens(), isCurrent: { true })
        let review = InboxStore(context, clock: { reviewTime }).review(interaction: WorkSamples.uuid)
        await review.refresh()
        return review
    }

    func testOptionsAreAnsweredByIDAndNeverByTypedText() async throws {
        let question = try detail(choice())
        XCTAssertEqual(question.decisions(at: reviewTime), [.respond, .askMore])
        XCTAssertFalse(question.needsChoiceElsewhere)
        let options = try XCTUnwrap(question.answerableChoice)
        XCTAssertEqual(options.response(for: ["free", "pro"]), "pro,free")
        XCTAssertNil(options.response(for: []))
        XCTAssertNil(options.response(for: ["gone"]))
        XCTAssertEqual(options.labels(of: "pro,free"), ["Pro", "Free"])
        XCTAssertNil(options.labels(of: "pro,gone"))
        XCTAssertNil(try detail(choice(multi: false)).choice?.response(for: ["free", "pro"]))
    }

    func testWithoutItsOptionsAChoiceIsAnsweredElsewhere() async throws {
        var unreadable = choice()
        unreadable["options"] = [["id": "a"]]
        for sent in [nil, unreadable, choice(ids: []), choice(ids: ["a,b"]), choice(ids: ["a", "a"])] {
            let question = try detail(sent)
            XCTAssertNil(question.choice)
            XCTAssertTrue(question.needsChoiceElsewhere)
            XCTAssertEqual(question.decisions(at: reviewTime), [])
        }
        XCTAssertEqual(try detail(choice(), ["can_decide": false]).decisions(at: reviewTime), [])
    }

    func testThePickedIDsAreSentAndOtherTextIsNot() async throws {
        transport.set(route, question(choice()))
        transport.set("/resolve", question(choice(), ["state": "responded", "response": "pro,free"]))
        let review = try await opened()
        XCTAssertFalse(review.mayAnswer(.respond("the cheap one"), at: reviewTime))
        XCTAssertFalse(review.mayAnswer(.respond("free,pro"), at: reviewTime))
        await review.decide(.respond("pro,free"))
        XCTAssertEqual(try transport.body("/resolve")["response"] as? String, "pro,free")
        XCTAssertEqual(try transport.body("/resolve")["decision"] as? String, "respond")
        XCTAssertEqual(review.result?.outcome, .resolved)
    }

    func testChangedOptionsAreReadAgainBeforeAnythingIsSent() async throws {
        transport.set(route, question(choice()))
        let review = try await opened()
        transport.set(route, question(choice(ids: ["team", "free"])))
        await review.decide(.respond("free"))
        XCTAssertEqual(review.result?.outcome, .changed)
        XCTAssertTrue(transport.requests("/resolve").isEmpty)
    }
}
