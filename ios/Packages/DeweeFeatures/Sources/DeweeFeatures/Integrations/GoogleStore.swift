import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The person's own Google connection, choosing a spreadsheet, and the sources that exist.
///
/// Signing in and choosing a file happen in the system browser. What became of them is read from the
/// server when the person comes back.
@MainActor
@Observable
public final class GoogleStore: WorkspaceStore {
    public enum Action: Equatable, Sendable {
        case connect, confirm, cancel, disconnect, pick
    }

    public enum PickResult: Equatable, Sendable {
        case waiting, added, failed, expired
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var status: GoogleStatus?
    public private(set) var sources: SourceBindingList?
    public private(set) var staleFailure: LoadFailure?
    public private(set) var inFlight: Action?
    public private(set) var problem: LoadFailure?
    public private(set) var pickResult: PickResult?

    private let context: WorkspaceContext
    @ObservationIgnored private var pickID: String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    /// Whether this server lets the person connect their Google account from the app.
    public var offersGoogle: Bool {
        context.capabilities.state(of: .sources, child: "google").isUsable
    }

    public func refresh() async {
        generation += 1
        let generation = generation
        let offersGoogle = offersGoogle
        do {
            let answer = try await context.whileCurrent { context -> (GoogleStatus?, SourceBindingList) in
                let status = offersGoogle
                    ? try await context.relay.googleStatus(workspaceID: context.workspaceID, tokens: context.tokens) : nil
                let sources = try await context.relay.sourceBindings(workspaceID: context.workspaceID, tokens: context.tokens)
                return (status, sources)
            }
            guard generation == self.generation, let (status, sources) = answer else { return }
            self.status = status
            self.sources = sources
            staleFailure = nil
            phase = .loaded
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                status = nil
                sources = nil
                phase = .failed(failure)
            }
            return
        }
        await checkPick()
    }

    public func close() {
        isClosed = true
        generation += 1
        status = nil
        sources = nil
        staleFailure = nil
        inFlight = nil
        problem = nil
        pickResult = nil
        pickID = nil
        phase = .loading
    }

    /// Google's consent page to open, or nil with `problem` set.
    public func connect() async -> URL? {
        let products = status?.connectableProducts ?? []
        return await perform(.connect) { context in
            let start = try await context.relay.connectGoogle(
                workspaceID: context.workspaceID, products: products, tokens: context.tokens)
            return HandoffLink.googleSignIn(start.authorizationURL)
        }
    }

    public func confirm() async {
        _ = await perform(.confirm) { context -> URL? in
            try await context.relay.confirmGoogle(workspaceID: context.workspaceID, tokens: context.tokens)
            return nil
        }
    }

    public func cancel() async {
        _ = await perform(.cancel) { context -> URL? in
            try await context.relay.cancelGoogle(workspaceID: context.workspaceID, tokens: context.tokens)
            return nil
        }
    }

    public func disconnect() async {
        _ = await perform(.disconnect) { context -> URL? in
            try await context.relay.disconnectGoogle(workspaceID: context.workspaceID, tokens: context.tokens)
            return nil
        }
    }

    /// The page for choosing the spreadsheet, or nil with `problem` set.
    public func pickSheet(name: String, layout: SheetLayout) async -> URL? {
        guard inFlight == nil else { return nil }
        pickResult = nil
        pickID = nil
        inFlight = .pick
        problem = nil
        defer { inFlight = nil }
        do {
            let start = try await context.whileCurrent {
                try await $0.relay.startGoogleSheetPick(
                    workspaceID: $0.workspaceID, name: name, layout: layout, tokens: $0.tokens)
            }
            guard !isClosed, let start else { return nil }
            guard let url = HandoffLink.https(start.pickerURL) else {
                problem = LoadFailure(kind: .unknown)
                return nil
            }
            pickID = start.pickID
            pickResult = .waiting
            return url
        } catch {
            if !isClosed { problem = LoadFailure(error) }
            return nil
        }
    }

    /// Asks what became of the spreadsheet that is being chosen.
    public func checkPick() async {
        guard let pickID, pickResult == .waiting else { return }
        let answer = try? await context.whileCurrent {
            try await $0.relay.googleSheetPick(workspaceID: $0.workspaceID, pickID: pickID, tokens: $0.tokens)
        }
        guard !isClosed, self.pickID == pickID, let answer else { return }
        switch answer.status {
        case .pending, .unknown: return
        case .failed: pickResult = .failed
        case .expired: pickResult = .expired
        case .completed:
            pickResult = .added
            self.pickID = nil
            await refresh()
        }
    }

    public func dismissProblem() { problem = nil }

    private func perform(_ action: Action, _ work: @Sendable (WorkspaceContext) async throws -> URL?) async -> URL? {
        guard inFlight == nil, !isClosed else { return nil }
        inFlight = action
        problem = nil
        defer { inFlight = nil }
        var link: URL?
        do {
            link = try await context.whileCurrent(work) ?? nil
            if action == .connect, link == nil, !isClosed { problem = LoadFailure(kind: .unknown) }
        } catch {
            if !isClosed { problem = LoadFailure(error) }
        }
        // Whatever happened, what is shown next is what the server says.
        if !isClosed { await refresh() }
        return link
    }
}
