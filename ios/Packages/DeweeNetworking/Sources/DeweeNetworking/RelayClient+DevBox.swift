import DeweeCore
import Foundation

/// A wake, sleep or stop the relay refused, with the reason it gave for a 503.
public struct DevBoxRefusal: RelayFailure, Equatable {
    public let relayError: RelayError
    /// `devbox_unavailable` (nothing changed) or `devbox_result_unknown`; the set may grow.
    public let reason: String?
}

/// DevBoxes: reading them, their recent tasks, and waking, sleeping and stopping one.
extension RelayClient {
    /// A wake, sleep or stop can take up to two minutes to answer.
    static let devboxActionTimeout: TimeInterval = 150

    /// `GET /workspaces/{id}/devboxes`. Reading never wakes a box.
    public func devboxes(workspaceID: String, tokens: AccessTokenProviding) async throws -> DevBoxList {
        try await send(RelayCall(method: "GET", path: ["workspaces", workspaceID, "devboxes"]), tokens: tokens)
    }

    /// `GET /workspaces/{id}/devboxes/{devboxId}`
    public func devbox(workspaceID: String, devboxID: String, tokens: AccessTokenProviding) async throws -> DevBox {
        try RelayInput.checkUUID(devboxID, "devbox id")
        let envelope: DevBoxEnvelope = try await send(
            RelayCall(method: "GET", path: ["workspaces", workspaceID, "devboxes", devboxID]), tokens: tokens)
        return envelope.devbox
    }

    /// `GET /workspaces/{id}/devboxes/{devboxId}/tasks`
    public func devboxTasks(
        workspaceID: String, devboxID: String, tokens: AccessTokenProviding
    ) async throws -> DevBoxTaskList {
        try RelayInput.checkUUID(devboxID, "devbox id")
        return try await send(
            RelayCall(method: "GET", path: ["workspaces", workspaceID, "devboxes", devboxID, "tasks"]), tokens: tokens)
    }

    /// `POST /workspaces/{id}/devboxes/{devboxId}/wake|sleep|stop`. Sent once: after a refused token
    /// the token is renewed and the refusal thrown, so only the person sends it again.
    public func controlDevBox(
        workspaceID: String, devboxID: String, action: DevBoxAction, request: DevBoxControlRequest,
        tokens: AccessTokenProviding
    ) async throws -> DevBoxControlResult {
        try RelayInput.checkUUID(devboxID, "devbox id")
        var call = RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "devboxes", devboxID, action.rawValue],
            body: try JSONEncoder().encode(request))
        call.timeout = Self.devboxActionTimeout
        call.sendsOnce = true
        let answer = try await perform(call, tokens: tokens, refusal: { _, body, error in
            let details = (try? JSONDecoder().decode(JSONValue.self, from: body))?["error"]?["details"]
            return DevBoxRefusal(relayError: error, reason: details?["reason"]?.nonEmptyString)
        })
        do {
            return try JSONDecoder().decode(DevBoxControlResult.self, from: answer.data)
        } catch {
            throw RelayError.decoding(requestID: answer.requestID)
        }
    }
}
