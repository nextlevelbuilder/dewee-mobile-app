import Foundation
import Observation

/// One thing a screen reads and shows, such as a task or a run, read again on demand.
///
/// `refresh()` is safe to call from `.task(id: open.refreshCount)`: what was read stays visible while
/// it is read again, and a late answer for a closed workspace is dropped.
@MainActor
@Observable
public final class LiveRead<Value: Sendable> {
    public private(set) var value: Value?
    /// Why the last read failed. With a `value`, that value may be out of date.
    public private(set) var failure: LoadFailure?
    public private(set) var isLoading = false

    private let context: WorkspaceContext
    private let read: @Sendable (WorkspaceContext) async throws -> Value
    @ObservationIgnored private var generation = 0

    public init(_ context: WorkspaceContext, read: @escaping @Sendable (WorkspaceContext) async throws -> Value) {
        self.context = context
        self.read = read
    }

    public func refresh() async {
        generation += 1
        let generation = generation
        isLoading = true
        do {
            let answer = try await context.whileCurrent(read)
            guard generation == self.generation else { return }
            isLoading = false
            guard let answer else { return }
            value = answer
            failure = nil
        } catch {
            guard generation == self.generation else { return }
            isLoading = false
            // The screen went away, which says nothing about the server.
            guard !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if failure.endsAccess { value = nil }
            self.failure = failure
        }
    }
}
