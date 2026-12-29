import Foundation

/// One dispatched Server-Sent Events message (WHATWG HTML, "event stream interpretation").
public struct SSEFrame: Equatable, Sendable {
    /// `event:` field; `nil` means the default type `message`.
    public let event: String?
    /// All `data:` lines joined with `\n`.
    public let data: String
    /// Last `id:` seen, if any.
    public let id: String?

    public init(event: String?, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// A typed `chat/stream` event. The relay forwards the runtime's snake_case frames unchanged.
///
/// Unknown event names become `.unknown` so newer servers never break an older app, and a known
/// event whose payload does not decode becomes `.malformed` instead of being guessed at.
public enum ChatStreamEvent: Equatable, Sendable {
    case started(runID: String?, sessionKey: String?)
    case messageDelta(String)
    case thinkingDelta(String)
    case messageCompleted(content: String)
    case error(ChatStreamFailure)
    case stopped
    /// A tool call showed a setup card. Only a sign to read the list again: the card is never
    /// taken from the stream.
    case setupCard
    case unknown(name: String)
    case malformed(name: String)

    /// Ends the stream: the relay always closes with one of these.
    public var isTerminal: Bool {
        switch self {
        case .messageCompleted, .error, .stopped: return true
        default: return false
        }
    }

    public init(frame: SSEFrame) {
        let name = frame.event ?? "message"
        let payload = Data(frame.data.utf8)
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ type: T.Type) -> T? { try? decoder.decode(type, from: payload) }

        switch name {
        case "chat.started":
            guard let body = decode(StartedPayload.self) else { self = .malformed(name: name); return }
            self = .started(runID: body.runID, sessionKey: body.sessionKey)
        case "message.delta", "thinking.delta":
            guard let body = decode(DeltaPayload.self) else { self = .malformed(name: name); return }
            self = name == "message.delta" ? .messageDelta(body.delta) : .thinkingDelta(body.delta)
        case "message.completed":
            guard let body = decode(CompletedPayload.self) else { self = .malformed(name: name); return }
            self = .messageCompleted(content: body.message.content)
        case "chat.error":
            guard let body = decode(ChatStreamFailure.self) else { self = .malformed(name: name); return }
            self = .error(body)
        case "chat.stopped":
            self = .stopped
        case "tool.call.completed" where decode(ToolPayload.self)?.hasCard == true:
            self = .setupCard
        default:
            self = .unknown(name: name)
        }
    }

    private struct ToolPayload: Decodable {
        let hasCard: Bool
        enum CodingKeys: String, CodingKey { case card = "ui_action" }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            hasCard = (try? container.decode(JSONValue.self, forKey: .card))?.isObject == true
        }
    }

    private struct StartedPayload: Decodable {
        let runID: String?
        let sessionKey: String?
        enum CodingKeys: String, CodingKey {
            case runID = "run_id"
            case sessionKey = "session_key"
        }
    }

    private struct DeltaPayload: Decodable {
        let delta: String
    }

    /// The runtime frame carries the finished reply under `message` (see the relay's
    /// `chat-stream-event-mapper.ts`, `assistantMessageFromPayload(payload.message)`).
    private struct CompletedPayload: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
    }
}

/// A stream event with the files a finished reply delivered. Files travel beside the event, so a
/// screen that only shows text keeps working with the event alone.
public struct ChatStreamUpdate: Equatable, Sendable {
    public let event: ChatStreamEvent
    public let files: [ChatFileRef]

    public init(event: ChatStreamEvent, files: [ChatFileRef] = []) {
        self.event = event
        self.files = files
    }

    public init(frame: SSEFrame) {
        event = ChatStreamEvent(frame: frame)
        guard case .messageCompleted = event,
              let body = try? JSONDecoder().decode(MediaPayload.self, from: Data(frame.data.utf8)) else {
            files = []
            return
        }
        files = Array((body.media ?? ReadableList([])).items.prefix(ChatFileSafety.maxFilesPerReply))
    }

    private struct MediaPayload: Decodable { let media: ReadableList<ChatFileRef>? }
}

/// `chat.error` payload. `turnAccepted` means the outcome is unknown and the turn must be
/// reconciled, never blindly resent.
public struct ChatStreamFailure: Decodable, Equatable, Sendable {
    public let code: String
    public let message: String?
    public let recoveryAction: String?
    public let turnAccepted: Bool
    /// How long to wait before retrying, when the relay said so (`wait_and_retry`).
    public let retryAfterSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case code, message
        case recoveryAction = "recovery_action"
        case turnAccepted = "turn_accepted"
        case retryAfterSeconds = "retry_after_seconds"
    }

    public init(code: String, message: String?, recoveryAction: String?, turnAccepted: Bool, retryAfterSeconds: Int? = nil) {
        self.code = code
        self.message = message
        self.recoveryAction = recoveryAction
        self.turnAccepted = turnAccepted
        self.retryAfterSeconds = retryAfterSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(String.self, forKey: .code)
        message = try? container.decodeIfPresent(String.self, forKey: .message)
        recoveryAction = try? container.decodeIfPresent(String.self, forKey: .recoveryAction)
        turnAccepted = (try? container.decodeIfPresent(Bool.self, forKey: .turnAccepted)) == true
        retryAfterSeconds = try? container.decodeIfPresent(Int.self, forKey: .retryAfterSeconds)
    }
}
