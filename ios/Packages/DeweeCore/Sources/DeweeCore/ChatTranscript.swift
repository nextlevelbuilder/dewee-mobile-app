import Foundation

/// A message as the chat screen shows it.
public struct ChatMessage: Equatable, Identifiable, Sendable {
    public enum Role: Equatable, Sendable {
        case user, assistant
    }

    public enum Delivery: Equatable, Sendable {
        /// Stored on the Gateway (read back from history).
        case stored
        /// Sent from this device; not yet read back from history.
        case sent
        /// The reply is still arriving.
        case streaming
        /// The reply was stopped before it finished.
        case stopped
        /// Not delivered, or its outcome is unknown until history is read again.
        case notConfirmed
    }

    public let id: String
    public let role: Role
    public var content: String
    public var delivery: Delivery
    /// Files the agent delivered with this reply.
    public var files: [ChatFileRef]
    /// Files the person attached to this message.
    public var attachments: [ChatAttachment]

    public init(
        id: String, role: Role, content: String, delivery: Delivery,
        files: [ChatFileRef] = [], attachments: [ChatAttachment] = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.delivery = delivery
        self.files = files
        self.attachments = attachments
    }
}

/// The messages of one chat: what history confirmed, followed by what this device sent or is
/// receiving. Pure value logic so it is tested without a network.
///
/// History is the source of truth. Reading it again (`applyHistory`) replaces every local message
/// that has settled, so a reply is never shown twice and nothing unconfirmed is presented as stored.
public struct ChatTranscript: Equatable, Sendable {
    public private(set) var stored: [ChatMessage] = []
    public private(set) var local: [ChatMessage] = []
    /// Where the next history read starts; nil until the first page arrives.
    public private(set) var nextCursor: String?
    private var localCounter = 0

    public init() {}

    public var messages: [ChatMessage] { stored + local }

    /// Applies one history page. `reset` (or the first page) replaces what is stored; later pages
    /// append, skipping ids already held. Settled local messages are dropped because history now
    /// holds them; a message still streaming is kept.
    /// - Returns: whether the page held a user message, so a turn of unknown outcome can be told apart.
    @discardableResult
    public mutating func applyHistory(_ page: ChatHistoryPage) -> Bool {
        let incoming = page.messages.compactMap { message -> ChatMessage? in
            switch message.role {
            case .user: return ChatMessage(id: message.id, role: .user, content: message.content, delivery: .stored, attachments: message.attachments)
            case .assistant: return ChatMessage(id: message.id, role: .assistant, content: message.content, delivery: .stored, files: message.files)
            case .tool: return nil // tool output is internal; the assistant's reply carries the outcome
            }
        }
        if page.reset || nextCursor == nil {
            stored = incoming
        } else {
            let known = Set(stored.map(\.id))
            stored += incoming.filter { !known.contains($0.id) }
        }
        nextCursor = page.nextCursor
        // A stopped partial reply stays until history holds a stored reply in its place.
        let storedReply = incoming.contains { $0.role == .assistant }
        local.removeAll { $0.delivery != .streaming && ($0.delivery != .stopped || storedReply) }
        return incoming.contains { $0.role == .user }
    }

    /// Adds the person's own message as sent and opens an empty streaming reply after it.
    /// - Parameter id: names the message, so it can be found again.
    public mutating func beginTurn(_ text: String, id: String? = nil, attachments: [ChatAttachment] = []) {
        local.append(ChatMessage(id: id ?? nextLocalID(), role: .user, content: text, delivery: .sent, attachments: attachments))
        local.append(ChatMessage(id: nextLocalID(), role: .assistant, content: "", delivery: .streaming))
    }

    /// Opens an empty streaming reply that no message of the person asked for, such as the one
    /// after a setup card was answered.
    public mutating func beginReply() {
        local.append(ChatMessage(id: nextLocalID(), role: .assistant, content: "", delivery: .streaming))
    }

    /// Ends such a reply without an answer: what arrived stays, marked, and no message of the
    /// person is touched.
    public mutating func failReply() {
        guard let index = local.lastIndex(where: { $0.delivery == .streaming }) else { return }
        if local[index].content.isEmpty { local.remove(at: index) } else { local[index].delivery = .notConfirmed }
    }

    /// Applies one stream event and the files that came with it to the open reply.
    public mutating func apply(_ update: ChatStreamUpdate) {
        if !update.files.isEmpty, let index = local.lastIndex(where: { $0.delivery == .streaming }) {
            local[index].files = update.files
        }
        apply(update.event)
    }

    /// Applies one stream event to the open reply.
    public mutating func apply(_ event: ChatStreamEvent) {
        guard let index = local.lastIndex(where: { $0.delivery == .streaming }) else { return }
        switch event {
        case .messageDelta(let delta):
            local[index].content += delta
        case .messageCompleted(let content):
            local[index].content = content
            local[index].delivery = .sent
        default:
            break
        }
    }

    /// Ends the open reply without an answer. A stopped reply keeps the text that arrived; a failed
    /// one marks the whole turn as not confirmed.
    public mutating func endTurn(stopped: Bool) {
        guard let index = local.lastIndex(where: { $0.delivery == .streaming }) else { return }
        if stopped {
            local[index].delivery = .stopped
            if local[index].content.isEmpty { local.remove(at: index) }
            return
        }
        let partial = local[index]
        local.remove(at: index)
        if !partial.content.isEmpty {
            local.append(ChatMessage(id: partial.id, role: .assistant, content: partial.content, delivery: .notConfirmed))
        }
        if let user = local.lastIndex(where: { $0.role == .user }) {
            local[user].delivery = .notConfirmed
        }
    }

    /// Shows a message whose outcome is not known, once.
    public mutating func showUnconfirmed(_ text: String, id: String, attachments: [ChatAttachment] = []) {
        guard !showsLocally(id) else { return }
        local.append(ChatMessage(id: id, role: .user, content: text, delivery: .notConfirmed, attachments: attachments))
    }

    /// Removes an unconfirmed message and what arrived of its reply (before resending it, or when it is
    /// back in the person's hands). Other messages stay.
    public mutating func removeUnconfirmed(_ id: String) {
        guard let start = local.firstIndex(where: { $0.id == id && $0.delivery == .notConfirmed }) else { return }
        let reply = local[(start + 1)...].prefix { $0.role == .assistant && $0.delivery == .notConfirmed }
        local.removeSubrange(start..<reply.endIndex)
    }

    /// Whether this message is shown as one of this device.
    public func showsLocally(_ id: String) -> Bool { local.contains { $0.id == id } }

    public var isStreaming: Bool { local.contains { $0.delivery == .streaming } }

    private mutating func nextLocalID() -> String {
        localCounter += 1
        return "local-\(localCounter)"
    }
}
