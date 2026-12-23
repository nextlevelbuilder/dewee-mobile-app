import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The person's own paired devices, the access agents have on them, and taking either back.
///
/// Nothing is shown as removed before the server says so. After every attempt the lists are read
/// again, and an unconfirmed attempt is only repeated with the idempotency key it was made with.
@MainActor
@Observable
public final class DevicesStore: WorkspaceStore {
    public enum Target: Hashable, Sendable {
        case device(String)
        case access(String)
    }

    public enum Result: Equatable, Sendable {
        case done
        /// It may or may not have happened.
        case unconfirmed
        case signedOut
        /// Only the person who enrolled the device may do this.
        case denied
        /// It was not there any more.
        case gone
        /// Certainly not done, and worth trying again.
        case busy
        /// Certainly not done, and trying again changes nothing.
        case refused
    }

    /// One removal the person is looking at, from the question to its answer.
    public struct Revocation: Equatable, Sendable {
        public enum Step: Equatable, Sendable {
            case confirming, working
            case finished(Result, requestID: String?)
        }

        public let target: Target
        /// What the person was asked about, so the answer names the same thing after a new read.
        public let name: String
        public internal(set) var step: Step
        let idempotencyKey: String
        /// The lists were read again since the last attempt and still show the target in force.
        public internal(set) var mayTryAgain = false
    }

    /// Access under the device it is on.
    public struct Group: Equatable, Identifiable, Sendable {
        public let id: String
        /// Nil for access on a device that is not in the list.
        public let device: PairedDevice?
        public let access: [DeviceAccess]
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var devices: [PairedDevice] = []
    public private(set) var access: [DeviceAccess] = []
    /// Access was read at least once; until then a device says nothing about it.
    public private(set) var hasReadAccess = false
    public private(set) var accessFailure: LoadFailure?
    public private(set) var staleFailure: LoadFailure?
    /// Rows the server sent that this app cannot show.
    public private(set) var unreadableDevices = 0
    public private(set) var unreadableAccess = 0
    public private(set) var revocation: Revocation?

    private let context: WorkspaceContext
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isClosed = false

    public init(_ context: WorkspaceContext) {
        self.context = context
    }

    public var groups: [Group] {
        let known = Set(devices.map(\.id))
        let onDevice = Dictionary(grouping: access, by: \.deviceID)
        var others: [String] = []
        for item in access where !known.contains(item.deviceID) && !others.contains(item.deviceID) {
            others.append(item.deviceID)
        }
        return devices.map { Group(id: $0.id, device: $0, access: onDevice[$0.id] ?? []) }
            + others.map { Group(id: $0, device: nil, access: onDevice[$0] ?? []) }
    }

    // MARK: - Reading

    public func refresh() async { _ = await read() }

    public func close() {
        isClosed = true
        generation += 1
        revocation = nil
        clear()
        phase = .loading
    }

    private func clear() {
        devices = []
        access = []
        hasReadAccess = false
        accessFailure = nil
        staleFailure = nil
        unreadableDevices = 0
        unreadableAccess = 0
    }

    /// - Returns: whether both lists were read and are the latest ones.
    private func read() async -> Bool {
        generation += 1
        let generation = generation
        async let deviceAnswer = answer { try await $0.relay.devices(workspaceID: $0.workspaceID, tokens: $0.tokens) }
        async let accessAnswer = answer { try await $0.relay.deviceGrants(workspaceID: $0.workspaceID, tokens: $0.tokens) }
        let (deviceResult, accessResult) = await (deviceAnswer, accessAnswer)
        guard generation == self.generation, !Task.isCancelled, let deviceResult, let accessResult else { return false }
        let readDevices = apply(deviceResult.flatMap(Self.enrolled))
        // Without a right to the devices, nothing of the access on them stays either.
        guard phase == .loaded else { return false }
        return apply(accessResult.flatMap(Self.readable)) && readDevices
    }

    private func answer<Value: Sendable>(
        _ work: @Sendable (WorkspaceContext) async throws -> Value
    ) async -> Swift.Result<Value, LoadFailure>? {
        do {
            return try await context.whileCurrent(work).map { .success($0) }
        } catch {
            return .failure(LoadFailure(error))
        }
    }

    private func apply(_ result: Swift.Result<ReadableList<PairedDevice>, LoadFailure>) -> Bool {
        switch result {
        case .success(let list):
            devices = list.items
            unreadableDevices = list.unreadableCount
            staleFailure = nil
            phase = .loaded
            return true
        case .failure(let failure):
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                clear()
                phase = .failed(failure)
            }
            return false
        }
    }

    private func apply(_ result: Swift.Result<(items: [DeviceAccess], unreadable: Int), LoadFailure>) -> Bool {
        switch result {
        case .success(let list):
            access = list.items
            unreadableAccess = list.unreadable
            hasReadAccess = true
            accessFailure = nil
            return true
        case .failure(let failure):
            if failure.endsAccess {
                access = []
                hasReadAccess = false
            }
            accessFailure = failure
            return false
        }
    }

    /// Devices still enrolled, each once. A list of rows none of which can be read is a failure,
    /// never "no devices".
    private static func enrolled(_ list: PairedDeviceList) -> Swift.Result<ReadableList<PairedDevice>, LoadFailure> {
        guard !list.devices.items.isEmpty || list.devices.unreadableCount == 0 else {
            return .failure(LoadFailure(kind: .unknown))
        }
        var seen: Set<String> = []
        let items = list.devices.items.filter { $0.state != .revoked && seen.insert($0.id).inserted }
        return .success(ReadableList(items, unreadableCount: list.devices.unreadableCount))
    }

    private static func readable(_ list: DeviceGrantList) -> Swift.Result<(items: [DeviceAccess], unreadable: Int), LoadFailure> {
        var seen: Set<String> = []
        let rows = list.grants.items.filter { seen.insert($0.id).inserted }
        let items = rows.compactMap(DeviceAccess.init)
        let unreadable = list.grants.unreadableCount + rows.count - items.count
        guard !items.isEmpty || unreadable == 0 else { return .failure(LoadFailure(kind: .unknown)) }
        return .success((items, unreadable))
    }

    // MARK: - Taking back

    /// Whether the lists show the target as something that can be taken back now.
    public func isInForce(_ target: Target) -> Bool {
        switch target {
        case .device(let id): return devices.contains { $0.id == id }
        case .access(let id): return access.contains { $0.id == id && $0.mayRevoke }
        }
    }

    /// Opens the question. Nothing is sent before `confirm()`.
    public func ask(_ target: Target, name: String) {
        guard revocation?.step != .working, isInForce(target) else { return }
        revocation = Revocation(target: target, name: name, step: .confirming, idempotencyKey: IdempotencyKey.make())
    }

    /// Closes the question or its answer. A request under way cannot be dismissed.
    public func dismiss() {
        if revocation?.step != .working { revocation = nil }
    }

    /// Sends the removal, or repeats the same one when it may be tried again.
    public func confirm() async {
        guard var current = revocation else { return }
        switch current.step {
        case .confirming: break
        case .finished where current.mayTryAgain: break
        default: return
        }
        current.step = .working
        current.mayTryAgain = false
        revocation = current

        let outcome = await send(current)
        guard !isClosed else { return }
        let readAgain = await read()
        guard !isClosed, revocation?.idempotencyKey == current.idempotencyKey else { return }
        let result = outcome.map { Self.result($0.outcome) } ?? .unconfirmed
        revocation?.step = .finished(result, requestID: result == .done ? nil : outcome?.requestID)
        revocation?.mayTryAgain = (result == .unconfirmed || result == .busy) && readAgain && isInForce(current.target)
    }

    private func send(_ revocation: Revocation) async -> DecisionResult? {
        let key = revocation.idempotencyKey
        do {
            switch revocation.target {
            case .device(let id):
                return try await context.whileCurrent {
                    try await $0.relay.revokeDevice(
                        workspaceID: $0.workspaceID, deviceID: id, idempotencyKey: key, tokens: $0.tokens)
                }.map { DecisionResult(outcome: DecisionOutcome(revoked: $0, id: id)) }
            case .access(let id):
                return try await context.whileCurrent {
                    try await $0.relay.revokeDeviceGrant(
                        workspaceID: $0.workspaceID, grantID: id, idempotencyKey: key, tokens: $0.tokens)
                }.map { grant in
                    // Access that ran out before the revoke arrived has ended all the same.
                    let ended = grant.id == id && grant.state == .expired
                    return DecisionResult(outcome: ended ? .resolved : DecisionOutcome(revoked: grant, id: id))
                }
            }
        } catch {
            return DecisionResult(writeFailure: error)
        }
    }

    private static func result(_ outcome: DecisionOutcome) -> Result {
        switch outcome {
        case .resolved: return .done
        case .gone: return .gone
        case .refused(let kind, _):
            switch kind {
            case .signedOut: return .signedOut
            case .denied, .notMember: return .denied
            case .rateLimited, .unavailable, .offline: return .busy
            case .notFound: return .gone
            case .unsupported, .invalid, .conflict, .unknown: return .refused
            }
        case .unknown, .resolvedElsewhere, .expired, .changed, .withdrawn, .earlierRunUnknown: return .unconfirmed
        }
    }
}
