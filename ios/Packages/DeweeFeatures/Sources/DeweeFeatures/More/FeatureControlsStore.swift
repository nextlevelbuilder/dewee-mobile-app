import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Why a workspace feature is on or off, most decisive reason first.
public enum FeatureFlagReason: Equatable, Sendable {
    /// Turned off for everyone by an emergency switch.
    case stopped
    /// The server's own setting holds it off.
    case heldBySystem
    /// Off because these features are off.
    case needs([String])
    case workspaceChoice
    case systemDefault
    case unknown
}

extension WorkspaceFeatureFlag {
    public var reason: FeatureFlagReason {
        if killed || source == .kill { return .stopped }
        if !effective {
            if cappedBySystem { return .heldBySystem }
            if !blockedBy.isEmpty { return .needs(blockedBy) }
        }
        switch source {
        case .override: return .workspaceChoice
        case .system: return .systemDefault
        case .kill, .unknown: return .unknown
        }
    }

    /// Features the server runs for every workspace are shown but never changed here.
    public var belongsToWorkspace: Bool { scope == "tenant" }
}

/// The workspace's feature switches, for owners and admins.
///
/// A change is shown only as the server reports it. Setting the same choice twice does no harm, but
/// after an unclear answer the live state is read first, so the person decides from what is true.
@MainActor
@Observable
public final class FeatureControlsStore: WorkspaceStore {
    public enum Choice: Hashable, Sendable {
        case on, off, followDefault

        var enabled: Bool? {
            switch self {
            case .on: return true
            case .off: return false
            case .followDefault: return nil
            }
        }
    }

    public struct Problem: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// The server refused; the choice is as it was.
            case refused(RelayErrorKind)
            /// The answer was unclear, and the live state shows it did not take effect.
            case notChanged
            /// The answer was unclear and the live state could not be read.
            case unconfirmed
        }

        public let flagID: String
        public let kind: Kind
        public let requestID: String?
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var flags: [WorkspaceFeatureFlag] = []
    /// Choices are kept but have no effect at the moment.
    public private(set) var choicesIgnored = false
    public private(set) var hasUnreadable = false
    public private(set) var staleFailure: LoadFailure?
    public private(set) var changing: String?
    public private(set) var problem: Problem?

    private let context: WorkspaceContext
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    public static func choice(of flag: WorkspaceFeatureFlag) -> Choice {
        switch flag.override {
        case true?: return .on
        case false?: return .off
        case nil: return .followDefault
        }
    }

    /// Whether to offer changing this feature. The server checks again.
    public func mayChange(_ flag: WorkspaceFeatureFlag) -> Bool {
        MoreEntry.features.state(in: context).isUsable && flag.belongsToWorkspace && !flag.killed && !choicesIgnored
            && changing == nil
    }

    public func refresh() async { _ = await read() }

    public func close() {
        isClosed = true
        generation += 1
        flags = []
        choicesIgnored = false
        hasUnreadable = false
        staleFailure = nil
        changing = nil
        problem = nil
        phase = .loading
    }

    public func dismissProblem() { problem = nil }

    /// - Returns: whether the server confirmed the change.
    @discardableResult
    public func set(_ id: String, to choice: Choice) async -> Bool {
        guard let flag = flags.first(where: { $0.id == id }), mayChange(flag), Self.choice(of: flag) != choice else {
            return false
        }
        changing = id
        problem = nil
        defer { if !isClosed { changing = nil } }
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.setFeatureFlag(
                    workspaceID: $0.workspaceID, flagID: id, enabled: choice.enabled, tokens: $0.tokens)
            }
            guard !isClosed, let answer else { return false }
            // Other features may depend on this one, so all of them are read again.
            let readAgain = await read()
            guard !isClosed else { return false }
            if !readAgain, answer.flag.id == id {
                flags = flags.map { $0.id == id ? answer.flag : $0 }
            }
            let confirmed = (answer.flag.id == id && answer.flag.override == choice.enabled)
                || (readAgain && live(id) == choice)
            if !confirmed { problem = Problem(flagID: id, kind: settled(id, choice, readAgain), requestID: nil) }
            return confirmed
        } catch {
            guard !isClosed else { return false }
            let result = DecisionResult(writeFailure: error)
            let readAgain = await read()
            guard !isClosed else { return false }
            switch result.outcome {
            case .refused(let kind, _):
                problem = Problem(flagID: id, kind: .refused(kind), requestID: result.requestID)
            case .gone:
                problem = Problem(flagID: id, kind: .refused(.notFound), requestID: result.requestID)
            default:
                if readAgain, live(id) == choice { return true }
                problem = Problem(flagID: id, kind: settled(id, choice, readAgain), requestID: result.requestID)
            }
            return false
        }
    }

    private func live(_ id: String) -> Choice? { flags.first { $0.id == id }.map(Self.choice) }

    private func settled(_ id: String, _ choice: Choice, _ readAgain: Bool) -> Problem.Kind {
        readAgain && live(id) != choice ? .notChanged : .unconfirmed
    }

    private func read() async -> Bool {
        generation += 1
        let generation = generation
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.featureFlags(workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard generation == self.generation, let answer else { return false }
            flags = answer.flags.items
            hasUnreadable = answer.flags.unreadableCount > 0
            choicesIgnored = answer.ignoreOverrides
            staleFailure = nil
            phase = .loaded
            return true
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return false }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                flags = []
                phase = .failed(failure)
            }
            return false
        }
    }
}
