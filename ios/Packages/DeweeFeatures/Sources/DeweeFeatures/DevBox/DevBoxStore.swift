import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// What came of a wake, sleep or stop, or of following a box that is starting.
public enum DevBoxNoteKind: Equatable, Sendable {
    case on, asleep, off
    /// The server took the request and the box is in another state than the action leads to.
    case taken
    case starting
    /// Still starting after the time it is followed closely.
    case slow
    case startFailed
    /// The person let the running work go on.
    case kept
    /// The box was not as it was read; nothing was done.
    case changed
    case busy, capacity, unavailable
    /// It may or may not have happened.
    case unknown
    /// The sign-in had to be renewed, and the request was not sent again.
    case notRepeated
    /// Certainly not sent.
    case notSent
    case limited
    case signedOut
    /// The sign-in lacks the permission: signing in again asks for it.
    case signInAgain
    case denied, gone
    /// DevBoxes are not offered here any more.
    case unavailableHere
    case refused
}

/// The DevBoxes this person may read, and what they asked of them.
///
/// An action is sent once per press and names the box as it was read. Running work is interrupted
/// only after the person confirmed it. After a refusal or a lost answer the box is read again before
/// anything more is offered. Reading never wakes a box.
@MainActor
@Observable
public final class DevBoxStore: WorkspaceStore {
    public struct Note: Equatable, Sendable {
        public let kind: DevBoxNoteKind
        /// Finished work on the box still waits for its checks.
        public var checksWaiting = false
        public var requestID: String?
        /// The box the note was written for: it goes once the box moved on.
        var state: DevBoxState?
        var revision: String?
    }

    /// An action that waits for the person to say that running work may be interrupted.
    public struct Confirmation: Equatable, Sendable {
        public let action: DevBoxAction
        let state: DevBoxState
        let revision: String
    }

    public struct Control: Equatable, Sendable {
        /// Sent and not answered yet.
        public internal(set) var sending: DevBoxAction?
        /// The box as it was when the button was pressed, for its wording while the answer is out.
        public internal(set) var pressedState: DevBoxState?
        public internal(set) var confirmation: Confirmation?
        public internal(set) var note: Note?
        /// The box has to be read again before anything more is offered.
        public internal(set) var mustReread = false
        var followUntil: Date?

        public var isFollowed: Bool { followUntil != nil }
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var boxes: [DevBox] = []
    /// The person may read more boxes than the list holds.
    public private(set) var isTruncated = false
    public private(set) var staleFailure: LoadFailure?
    public private(set) var controls: [String: Control] = [:]

    /// How often a box that was woken here is read while it starts.
    public static let followInterval: TimeInterval = 5
    /// How long it is read that often.
    public static let followLimit: TimeInterval = 10 * 60

    private let context: WorkspaceContext
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    /// Goes up with every newer word on a box, so an older read never puts the earlier state back.
    @ObservationIgnored private var generation = 0
    /// The same for one box, so a newer word on one never drops the read of another.
    @ObservationIgnored private var epochs: [String: Int] = [:]
    @ObservationIgnored private var isClosed = false

    public init(
        _ context: WorkspaceContext, now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = {
            try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000))
        }
    ) {
        self.context = context
        self.now = now
        self.sleep = sleep
    }

    public func box(_ id: String) -> DevBox? { boxes.first { $0.id == id } }

    public func control(of id: String) -> Control { controls[id] ?? Control() }

    /// Whether this server and sign-in cover waking, sleeping and stopping at all.
    public var controlState: CapabilityState { context.capabilities.state(of: .devboxControl) }

    /// The buttons a box offers now. A box that is starting, failed or in a state this app does not
    /// know gets none.
    public func offers(for box: DevBox) -> [DevBoxAction] {
        let control = control(of: box.id)
        guard controlState.isUsable, box.canControl, box.revision != nil, control.sending == nil,
              control.confirmation == nil, !control.mustReread else { return [] }
        return Self.actions(in: box.state)
    }

    public static func actions(in state: DevBoxState) -> [DevBoxAction] {
        switch state {
        case .sleeping, .stopped: return [.wake]
        case .ready: return [.sleep, .stop]
        case .unprovisioned, .provisioning, .failed, .unknown: return []
        }
    }

    // MARK: - Reading

    public func refresh() async {
        guard !isClosed else { return }
        generation += 1
        let generation = generation
        do {
            let list = try await context.whileCurrent {
                try await $0.relay.devboxes(workspaceID: $0.workspaceID, tokens: $0.tokens)
            }
            guard let list, generation == self.generation, !isClosed else { return }
            boxes = list.devboxes
            isTruncated = list.truncated
            staleFailure = nil
            phase = .loaded
            for id in controls.keys { settle(id, with: box(id)) }
        } catch {
            guard generation == self.generation, !isClosed, !Task.isCancelled else { return }
            let failure = LoadFailure(error)
            if phase == .loaded, !failure.endsAccess {
                staleFailure = failure
            } else {
                boxes = []
                controls = [:]
                isTruncated = false
                staleFailure = nil
                phase = .failed(failure)
            }
        }
    }

    /// Reads one box again. A box that is gone leaves the list.
    public func reread(_ id: String) async {
        guard !isClosed else { return }
        let epoch = epochs[id, default: 0]
        do {
            let answer = try await context.whileCurrent {
                try await $0.relay.devbox(workspaceID: $0.workspaceID, devboxID: id, tokens: $0.tokens)
            }
            guard let answer, answer.id == id, epoch == epochs[id, default: 0], !isClosed else { return }
            replace(answer)
            settle(id, with: answer)
        } catch {
            guard epoch == epochs[id, default: 0], !isClosed, !Task.isCancelled else { return }
            if LoadFailure(error).kind == .notFound {
                supersede(id)
                boxes.removeAll { $0.id == id }
                controls[id]?.mustReread = false
                controls[id]?.followUntil = nil
            }
        }
    }

    /// Takes a fresh read of a box into what is said about it.
    private func settle(_ id: String, with box: DevBox?) {
        guard var control = controls[id] else { return }
        defer { controls[id] = control }
        if control.followUntil != nil {
            guard box?.state != .provisioning else { return }
            control.followUntil = nil
            control.note = box.map { box in
                let kind: DevBoxNoteKind = box.state == .ready ? .on : box.state == .failed ? .startFailed : .taken
                return Note(kind: kind, state: box.state)
            }
            return
        }
        guard let box else {
            control.mustReread = false
            return
        }
        if control.mustReread {
            // The first read says which box the note is about.
            control.mustReread = false
            control.note?.state = box.state
            control.note?.revision = box.revision
        } else if let note = control.note, Self.movedOn(note.state, note.revision, from: box) {
            control.note = nil
        }
    }

    private static func movedOn(_ state: DevBoxState?, _ revision: String?, from box: DevBox) -> Bool {
        if let state, state != box.state { return true }
        if let revision, let current = box.revision, revision != current { return true }
        return false
    }

    /// Drops the reads that are under way: they may show the box as it was.
    private func supersede(_ id: String) {
        generation += 1
        epochs[id, default: 0] += 1
    }

    private func replace(_ box: DevBox) {
        if let index = boxes.firstIndex(where: { $0.id == box.id }) { boxes[index] = box }
    }

    /// Reads the boxes that are starting every few seconds, for as long as a screen shows them and
    /// calls this.
    public func follow() async {
        while !isClosed, !Task.isCancelled, controls.values.contains(where: \.isFollowed) {
            do { try await sleep(Self.followInterval) } catch { return }
            guard !Task.isCancelled else { return }
            for (id, control) in controls {
                guard let until = control.followUntil else { continue }
                if now() >= until {
                    controls[id]?.followUntil = nil
                    controls[id]?.note = Note(kind: .slow, state: .provisioning)
                } else {
                    await reread(id)
                }
            }
        }
    }

    public func close() {
        isClosed = true
        generation += 1
        boxes = []
        controls = [:]
        isTruncated = false
        staleFailure = nil
        phase = .loading
    }

    // MARK: - Asking

    /// Sends what the person pressed, once.
    public func press(_ action: DevBoxAction, on id: String) async {
        guard let box = box(id), offers(for: box).contains(action), let revision = box.revision else { return }
        await send(action, id, state: box.state, revision: revision, interrupt: false)
    }

    /// The person said the running work may be interrupted. It names the box they acted on.
    public func confirmInterrupt(_ id: String) async {
        guard let asked = controls[id]?.confirmation, controls[id]?.sending == nil else { return }
        await send(asked.action, id, state: asked.state, revision: asked.revision, interrupt: true)
    }

    /// The person let the work go on. A box that moved on meanwhile is not called unchanged.
    public func keepWork(_ id: String) {
        guard let asked = controls[id]?.confirmation else { return }
        controls[id]?.confirmation = nil
        guard let box = box(id), !Self.movedOn(asked.state, asked.revision, from: box) else { return }
        controls[id]?.note = Note(kind: .kept, state: box.state, revision: box.revision)
    }

    private func send(
        _ action: DevBoxAction, _ id: String, state: DevBoxState, revision: String, interrupt: Bool
    ) async {
        guard !isClosed, controls[id]?.sending == nil else { return }
        // Set before the first wait, so a second press sends nothing.
        controls[id] = Control(sending: action, pressedState: state)
        let request = DevBoxControlRequest(revision: revision, interruptTasks: interrupt)
        do {
            let result = try await context.whileCurrent {
                try await $0.relay.controlDevBox(
                    workspaceID: $0.workspaceID, devboxID: id, action: action, request: request, tokens: $0.tokens)
            }
            guard let result, !isClosed else { return }
            guard result.devbox.id == id else { return await fail(id, .unknown, state: state) }
            supersede(id)
            replace(result.devbox)
            controls[id] = answered(action, result)
        } catch {
            guard !isClosed else { return }
            let failure = LoadFailure(error)
            guard let kind = Self.outcome(of: error) else {
                // Work is running. Waking never interrupts anything, so that answer is a refusal.
                if action == .wake { return await fail(id, .refused, state: state, requestID: failure.requestID) }
                controls[id] = Control(confirmation: Confirmation(action: action, state: state, revision: revision))
                return
            }
            await fail(id, kind, state: state, requestID: failure.requestID)
        }
    }

    private func answered(_ action: DevBoxAction, _ result: DevBoxControlResult) -> Control {
        let state = result.devbox.state
        var note: Note
        var followUntil: Date?
        if action == .wake, state == .provisioning {
            note = Note(kind: .starting, state: state)
            followUntil = now().addingTimeInterval(Self.followLimit)
        } else {
            let kind: DevBoxNoteKind
            switch state {
            case .ready: kind = .on
            case .sleeping: kind = .asleep
            case .stopped: kind = .off
            case .unprovisioned, .provisioning, .failed, .unknown: kind = .taken
            }
            note = Note(kind: kind, state: state)
        }
        note.checksWaiting = result.checksWaiting == true
        return Control(note: note, followUntil: followUntil)
    }

    private func fail(_ id: String, _ kind: DevBoxNoteKind, state: DevBoxState, requestID: String? = nil) async {
        var note = Note(kind: kind, requestID: requestID)
        switch kind {
        case .notSent, .limited, .signedOut, .signInAgain:
            // Says nothing about the box, so the one shown is as good as it was.
            note.state = box(id)?.state
            note.revision = box(id)?.revision
            controls[id] = Control(note: note)
        default:
            supersede(id)
            controls[id] = Control(note: note, mustReread: true)
            await reread(id)
        }
    }

    /// What a failed action means; nil when work is running and the person has to decide. Only a
    /// clear refusal, or a request that never left, says that nothing happened.
    static func outcome(of error: Error) -> DevBoxNoteKind? {
        if let auth = error as? AuthError {
            if case .refreshUnavailable = auth { return .notSent }
            return .signedOut
        }
        guard let relay = (error as? RelayFailure)?.relayError else { return .unknown }
        switch relay {
        case .invalidInput:
            return .refused
        case .transport(let code, _):
            return ChatFailure.neverSentTransportCodes.contains(code) ? .notSent : .unknown
        case .server(let status, let code, _, _, _):
            switch code {
            case "devbox_changed", "conflict": return .changed
            case "devbox_busy": return .busy
            case "devbox_tasks_running": return nil
            case "devbox_capacity": return .capacity
            case "scope_required": return .signInAgain
            case "forbidden": return .denied
            case "not_found": return .gone
            case "client_unavailable", "unsupported": return .unavailableHere
            case "rate_limited": return .limited
            case "runtime_unavailable":
                return (error as? DevBoxRefusal)?.reason == "devbox_unavailable" ? .unavailable : .unknown
            default: break
            }
            if ChatFailure.isUnsettled(status) { return .unknown }
            switch status {
            // The token was renewed and the request not sent again.
            case 401: return .notRepeated
            case 403: return .denied
            case 404: return .gone
            case 409: return .changed
            case 429: return .limited
            default: return .refused
            }
        case .unexpectedStatus, .decoding, .streamEndedWithoutTerminal, .responseTooLarge:
            return .unknown
        }
    }
}
