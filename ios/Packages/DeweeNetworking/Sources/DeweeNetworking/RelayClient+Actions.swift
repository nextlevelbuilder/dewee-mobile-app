import DeweeCore
import Foundation

/// A card answer the relay refused with a conflict: the card as it stands, and for one that needs a
/// secret, where to finish it. Nothing was done by this request.
public struct SetupActionRefusal: RelayFailure, Equatable {
    public let relayError: RelayError
    public let card: SetupAction?
    /// The server's word; check its origin before opening it.
    public let consoleURL: String?

    public var code: String? {
        guard case .server(_, let code, _, _, _) = relayError else { return nil }
        return code
    }

    init(body: Data, error: RelayError) {
        relayError = error
        let answer = try? JSONDecoder().decode(Answer.self, from: body)
        card = answer?.action
        consoleURL = answer?.consoleURL
    }

    private struct Answer: Decodable {
        let action: SetupAction?
        let consoleURL: String?

        enum CodingKeys: String, CodingKey { case action, error }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            action = try? container.decode(SetupAction.self, forKey: .action)
            consoleURL = (try? container.decode(JSONValue.self, forKey: .error))?["details"]?["console_url"]?.nonEmptyString
        }
    }
}

/// Setup cards. Served while `meta.supports.setup_actions` is true and the `actions` capability is on.
extension RelayClient {
    /// `GET /workspaces/{id}/actions`: one chat's cards, newest first.
    public func setupActions(
        workspaceID: String, sessionKey: String, status: SetupActionStatus? = nil, tokens: AccessTokenProviding
    ) async throws -> SetupActionList {
        _ = try RelayInput.sessionKeySegment(sessionKey)
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "actions"],
            query: RelayInput.query([("session_key", sessionKey), ("status", status?.rawValue)])
        ), tokens: tokens)
    }

    /// `POST /workspaces/{id}/actions/{action_id}/respond`. A conflict throws `SetupActionRefusal`.
    public func respondSetupAction(
        workspaceID: String, actionID: String, response: SetupResponse, tokens: AccessTokenProviding
    ) async throws -> SetupRespondResult {
        try RelayInput.checkRecordID(actionID, "card id", maxLength: 128)
        let body = try JSONEncoder().encode(response)
        guard body.count <= SetupResponse.maxBytes else { throw RelayError.invalidInput("answer") }
        let answer = try await perform(
            RelayCall(method: "POST", path: ["workspaces", workspaceID, "actions", actionID, "respond"], body: body),
            tokens: tokens,
            refusal: { status, body, error in status == 409 ? SetupActionRefusal(body: body, error: error) : nil })
        do {
            return try JSONDecoder().decode(SetupRespondResult.self, from: answer.data)
        } catch {
            throw RelayError.decoding(requestID: answer.requestID)
        }
    }
}

/// The relay did not take the turn that hands a card's answer to the agent, and said why
/// (`continuation_sent`, `continuation_in_progress`, `action_closed`).
public struct ChatContinuationRefusal: RelayFailure, Equatable {
    public let relayError: RelayError
    public let reason: String
}
