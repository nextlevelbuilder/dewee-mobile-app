import DeweeCore
import Foundation

public enum TeamTaskFilter: String, CaseIterable, Sendable {
    case active
    case inReview = "in_review"
    case completed, all
}

/// Tasks, runs, teams and agents.
extension RelayClient {
    /// `GET /workspaces/{id}/tasks`
    public func tasks(
        workspaceID: String, mineOnly: Bool = false, status: WorkTaskStatus? = nil,
        limit: Int? = nil, offset: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> WorkTaskList {
        guard status != .unknown else { throw RelayError.invalidInput("task status") }
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "tasks"],
            query: RelayInput.query([("mine", mineOnly ? "true" : nil), ("status", status?.rawValue)])
                + Self.page(limit, offset)
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/tasks/{taskId}`
    public func task(workspaceID: String, taskID: String, tokens: AccessTokenProviding) async throws -> WorkTask {
        try RelayInput.checkUUID(taskID, "task id")
        let envelope: WorkTaskEnvelope = try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "tasks", taskID]
        ), tokens: tokens)
        return envelope.task
    }

    /// `POST …/tasks/{taskId}/stop`. The answer is the task as it is now, which may still be running.
    /// Use one key for one stop a person asked for, also when that stop is sent again.
    public func stopTask(
        workspaceID: String, taskID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> WorkTask {
        try RelayInput.checkUUID(taskID, "task id")
        let envelope: WorkTaskEnvelope = try await decide(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "tasks", taskID, "stop"],
            body: Data("{}".utf8), idempotencyKey: idempotencyKey
        ), liveKey: "task", live: WorkTask.self, tokens: tokens)
        return envelope.task
    }

    /// `GET /workspaces/{id}/runs/{runId}/timeline`
    public func runTimeline(
        workspaceID: String, runID: String, limit: Int? = nil, offset: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> RunTimeline {
        try RelayInput.checkRecordID(runID, "run id", maxLength: 200)
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "runs", runID, "timeline"], query: Self.page(limit, offset)
        ), tokens: tokens)
    }

    /// `GET /workspaces/{id}/teams`
    public func teams(
        workspaceID: String, limit: Int? = nil, offset: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> TeamList {
        try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "teams"], query: Self.page(limit, offset)
        ), tokens: tokens)
    }

    /// `GET …/teams/{teamId}/tasks`
    public func teamTasks(
        workspaceID: String, teamID: String, filter: TeamTaskFilter? = nil,
        limit: Int? = nil, offset: Int? = nil, tokens: AccessTokenProviding
    ) async throws -> TeamTaskList {
        try RelayInput.checkUUID(teamID, "team id")
        return try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "teams", teamID, "tasks"],
            query: RelayInput.query([("filter", filter?.rawValue)]) + Self.page(limit, offset)
        ), tokens: tokens)
    }

    /// `GET …/teams/{teamId}/tasks/{taskId}`
    public func teamTask(
        workspaceID: String, teamID: String, taskID: String, tokens: AccessTokenProviding
    ) async throws -> TeamTask {
        try RelayInput.checkUUID(teamID, "team id")
        try RelayInput.checkUUID(taskID, "task id")
        let envelope: TeamTaskEnvelope = try await send(RelayCall(
            method: "GET", path: ["workspaces", workspaceID, "teams", teamID, "tasks", taskID]
        ), tokens: tokens)
        return envelope.task
    }

    /// `POST …/tasks/{taskId}/approve`. Check the returned status: a replayed key answers with the
    /// task as it is now.
    public func approveTeamTask(
        workspaceID: String, teamID: String, taskID: String, idempotencyKey: String, tokens: AccessTokenProviding
    ) async throws -> TeamTask {
        try await reviewTeamTask(workspaceID, teamID, taskID, "approve", body: [:], key: idempotencyKey, tokens: tokens)
    }

    /// `POST …/tasks/{taskId}/reject`
    public func rejectTeamTask(
        workspaceID: String, teamID: String, taskID: String, reason: String? = nil, idempotencyKey: String,
        tokens: AccessTokenProviding
    ) async throws -> TeamTask {
        let reason = try RelayInput.text(reason, "reason", maxLength: 2000)
        return try await reviewTeamTask(
            workspaceID, teamID, taskID, "reject", body: reason.map { ["reason": $0] } ?? [:], key: idempotencyKey,
            tokens: tokens
        )
    }

    private func reviewTeamTask(
        _ workspaceID: String, _ teamID: String, _ taskID: String, _ action: String, body: [String: String],
        key: String, tokens: AccessTokenProviding
    ) async throws -> TeamTask {
        try RelayInput.checkUUID(teamID, "team id")
        try RelayInput.checkUUID(taskID, "task id")
        let envelope: TeamTaskEnvelope = try await decide(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "teams", teamID, "tasks", taskID, action],
            body: try JSONEncoder().encode(body), idempotencyKey: key
        ), liveKey: "task", live: TeamTask.self, tokens: tokens)
        return envelope.task
    }

    /// `GET /workspaces/{id}/agents`
    public func agents(workspaceID: String, tokens: AccessTokenProviding) async throws -> AgentList {
        try await send(RelayCall(method: "GET", path: ["workspaces", workspaceID, "agents"]), tokens: tokens)
    }

    /// `limit` and `offset`, held to at least 1 and 0.
    static func page(_ limit: Int?, _ offset: Int?) -> [URLQueryItem] {
        RelayInput.query([
            ("limit", limit.map { String(max(1, $0)) }), ("offset", offset.map { String(max(0, $0)) }),
        ])
    }
}
