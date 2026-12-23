import DeweeCore
import DeweeTestSupport
import Foundation

func approval(_ changes: [String: Any] = [:]) throws -> Approval {
    try JSONDecoder().decode(Approval.self, from: WorkSamples.json(WorkSamples.approval(changes)))
}

func interactionCase(_ changes: [String: Any] = [:]) throws -> InteractionCase {
    try JSONDecoder().decode(InteractionCase.self, from: WorkSamples.json(WorkSamples.interactionCase(changes)))
}

func workTask(status: String, _ changes: [String: Any] = [:]) throws -> WorkTask {
    try JSONDecoder().decode(WorkTask.self, from: WorkSamples.json(WorkSamples.task(status: status, changes)))
}

func teamTask(status: String) throws -> TeamTask {
    try JSONDecoder().decode(TeamTask.self, from: WorkSamples.json(WorkSamples.task(status: status)))
}
