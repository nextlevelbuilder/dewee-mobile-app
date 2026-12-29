import DeweeCore
import DeweeNetworking
import Foundation

/// What the DevBox screens ask of the relay.
public protocol DevBoxRelay: Sendable {
    func devboxes(workspaceID: String, tokens: AccessTokenProviding) async throws -> DevBoxList
    func devbox(workspaceID: String, devboxID: String, tokens: AccessTokenProviding) async throws -> DevBox
    func devboxTasks(workspaceID: String, devboxID: String, tokens: AccessTokenProviding) async throws -> DevBoxTaskList
    func controlDevBox(
        workspaceID: String, devboxID: String, action: DevBoxAction, request: DevBoxControlRequest,
        tokens: AccessTokenProviding
    ) async throws -> DevBoxControlResult
}

extension RelayClient: DevBoxRelay {}

extension LiveRead where Value == [DevBoxTask] {
    /// The recent tasks of one DevBox, newest first. Reading never wakes it.
    public static func devboxTasks(_ devboxID: String, in context: WorkspaceContext) -> LiveRead<[DevBoxTask]> {
        LiveRead<[DevBoxTask]>(context) {
            try await $0.relay.devboxTasks(workspaceID: $0.workspaceID, devboxID: devboxID, tokens: $0.tokens).tasks
        }
    }
}
