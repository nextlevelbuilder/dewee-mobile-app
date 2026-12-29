import Foundation

/// Setup cards (`dewee.ui-action.v1`): something an agent asks of the person in a chat.
///
/// A card is answered only as the workspace's own list holds it, never as a stream showed it. What
/// it asks is read only when every field of it is known; a card with anything else is read-only.
public enum SetupActionKind: String, WireEnum, CaseIterable {
    case choiceRequest = "choice_request"
    case secretRequest = "secret_request"
    case oauthRequest = "oauth_request"
    case permissionRequest = "permission_request"
    case installRequest = "install_request"
    case uploadRequest = "upload_request"
    case planReview = "plan_review"
    case connectionTest = "connection_test"
    case commandPreview = "command_preview"
    case setupProgress = "setup_progress"
    case handoff
    case supportTicketReview = "support_ticket_review"
    case pairingRequest = "pairing_request"
    case channelClaim = "channel_claim"
    case unknown

    /// Kinds a person can answer in this app.
    public var isAnsweredInApp: Bool {
        switch self {
        case .choiceRequest, .commandPreview, .connectionTest, .uploadRequest: return true
        default: return false
        }
    }

    /// Kinds that only show progress or a next step; nothing in them waits for an answer.
    public var isInformation: Bool { self == .setupProgress || self == .handoff }
}

public enum SetupActionStatus: String, WireEnum, CaseIterable {
    case pending, resolved, cancelled, expired, failed
    case unknown

    /// The server clearly says nothing more can happen to the card.
    public var isOver: Bool {
        switch self {
        case .resolved, .cancelled, .expired, .failed: return true
        case .pending, .unknown: return false
        }
    }
}

public struct SetupOption: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let detail: String
}

public struct SetupChoice: Equatable, Sendable {
    public let options: [SetupOption]
    public let allowsMany: Bool
    public let allowsFreeText: Bool
    /// Picked beforehand; at most one unless many are allowed.
    public let suggested: [String]
}

public struct SetupCommand: Equatable, Sendable {
    /// Every argument as a shell would take it, with unseen characters spelled out.
    public let line: String
    public let detail: String
    /// False for a command shown only in part or blocked by policy: it can be cancelled, not confirmed.
    public let mayConfirm: Bool
}

public struct SetupUpload: Equatable, Sendable {
    /// Extensions (`.csv`), types (`text/csv`) or families (`image/*`); empty takes any file.
    public let accept: [String]
    public let maxBytes: Int
    public let allowsMany: Bool

    /// The most one chosen file may weigh: the card's bound, and never more than an upload takes.
    public var byteLimit: Int { min(maxBytes, ChatFileSafety.maxUploadBytes) }

    /// Whether the card takes this file, by its extension, its type or its type's family.
    public func accepts(fileName: String, mimeType: String) -> Bool {
        guard !accept.isEmpty else { return true }
        let name = fileName.lowercased()
        let type = mimeType.lowercased()
        return accept.contains { raw in
            let rule = raw.lowercased()
            if rule.hasPrefix(".") { return name.hasSuffix(rule) }
            return rule.hasSuffix("/*") ? type.hasPrefix(rule.dropLast()) : type == rule
        }
    }
}

/// What a card asks, for the kinds a person can answer here.
public enum SetupAsk: Equatable, Sendable {
    case choice(SetupChoice)
    case command(SetupCommand)
    /// Checks the connection to the named target.
    case connectionTest(target: String)
    case upload(SetupUpload)
}

/// A stored answer to a question, in the words its card offered.
public struct SetupAnswerWords: Equatable, Sendable {
    public let picked: [String]
    public let text: String
}

/// One setup card as the server holds it.
public struct SetupAction: Decodable, Equatable, Identifiable, Sendable {
    public static let schema = "dewee.ui-action.v1"
    public static let maxFreeTextLength = 2000
    static let maxOptions = 8

    public let id: String
    public let kind: SetupActionKind
    public let status: SetupActionStatus
    public let title: String
    public let body: String
    public let sessionKey: String
    public let createdAt: RelayTime
    public let expiresAt: RelayTime
    /// The answer is stored, the agent has not had it, and this person may hand it over.
    public let continuationOwed: Bool
    /// Nil for a kind or a shape this app cannot answer.
    public let ask: SetupAsk?
    /// The stored answer of a resolved question.
    public let answer: SetupAnswerWords?
    /// Why the last connection test failed, as the server's code; the card is still open.
    public let testFailure: String?

    enum CodingKeys: String, CodingKey {
        case schema, id, kind, status, title, body, payload, result
        case sessionKey = "session_key"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case attemptCount = "attempt_count"
        case continuationOwed = "continuation_owed"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A card of another schema version is not rendered, and one that names no chat cannot be
        // bound to one.
        guard try container.decode(String.self, forKey: .schema) == Self.schema else {
            throw DecodingError.dataCorruptedError(forKey: .schema, in: container, debugDescription: "unknown card schema")
        }
        id = try container.decodeID(.id)
        sessionKey = try container.decodeID(.sessionKey)
        kind = try container.decode(SetupActionKind.self, forKey: .kind)
        status = try container.decode(SetupActionStatus.self, forKey: .status)
        title = SetupText.clean(try container.decode(String.self, forKey: .title))
        body = SetupText.clean(container.readable(String.self, .body) ?? "")
        createdAt = try container.decode(RelayTime.self, forKey: .createdAt)
        expiresAt = try container.decode(RelayTime.self, forKey: .expiresAt)
        _ = try container.decode(Int.self, forKey: .attemptCount)
        let payload = try container.decode([String: JSONValue].self, forKey: .payload)
        let result = container.readable([String: JSONValue].self, .result)
        ask = Self.ask(kind, payload)
        answer = status == .resolved ? Self.words(ask, result) : nil
        if kind == .connectionTest, status == .pending, result?["ok"]?.boolValue == false {
            testFailure = result?["error_class"]?.stringValue ?? ""
        } else {
            testFailure = nil
        }
        continuationOwed = status == .resolved && container.readable(Bool.self, .continuationOwed) == true
    }

    /// Whether the card still takes an answer. A card past its time takes none, whatever its status.
    public func isOpen(at now: Date) -> Bool {
        guard status == .pending, let expiry = expiresAt.date else { return false }
        return expiry > now
    }

    /// The status to show: `expired` once the time passed, which no later answer may say.
    public func shownStatus(at now: Date) -> SetupActionStatus {
        status == .pending && !isOpen(at: now) ? .expired : status
    }

    /// The card once the agent has its answer, or nobody can hand it over.
    public func settled() -> SetupAction { SetupAction(self, continuationOwed: false) }

    private init(_ other: SetupAction, continuationOwed: Bool) {
        id = other.id
        kind = other.kind
        status = other.status
        title = other.title
        body = other.body
        sessionKey = other.sessionKey
        createdAt = other.createdAt
        expiresAt = other.expiresAt
        ask = other.ask
        answer = other.answer
        testFailure = other.testFailure
        self.continuationOwed = continuationOwed
    }

    // MARK: What a card asks

    private static func ask(_ kind: SetupActionKind, _ payload: [String: JSONValue]) -> SetupAsk? {
        switch kind {
        case .choiceRequest: return choice(payload)
        case .commandPreview: return command(payload)
        case .connectionTest: return connectionTest(payload)
        case .uploadRequest: return upload(payload)
        default: return nil
        }
    }

    private static func only(_ fields: [String: JSONValue], _ known: Set<String>) -> Bool {
        fields.keys.allSatisfy(known.contains)
    }

    private static func isFlag(_ value: JSONValue?) -> Bool { value == nil || value?.boolValue != nil }

    /// Cleaned text of at most `max` characters; nil for anything else. Absent reads as empty.
    private static func optionalText(_ value: JSONValue?, _ max: Int) -> String? {
        guard let value else { return "" }
        return text(value, max)
    }

    private static func text(_ value: JSONValue?, _ max: Int) -> String? {
        guard let raw = value?.stringValue, raw.unicodeScalars.count <= max else { return nil }
        return SetupText.clean(raw)
    }

    private static func choice(_ payload: [String: JSONValue]) -> SetupAsk? {
        guard only(payload, ["purpose", "options", "multi", "allow_free_text", "suggested"]),
              isFlag(payload["multi"]), isFlag(payload["allow_free_text"]),
              let raw = payload["options"]?.arrayValue, (1...maxOptions).contains(raw.count) else { return nil }
        var options: [SetupOption] = []
        for entry in raw {
            guard case .object(let fields) = entry, only(fields, ["id", "label", "description"]),
                  let id = fields["id"]?.stringValue, isOptionID(id), !options.contains(where: { $0.id == id }),
                  let label = text(fields["label"], 80), !label.isEmpty,
                  let detail = optionalText(fields["description"], 200) else { return nil }
            options.append(SetupOption(id: id, label: label, detail: detail))
        }
        let allowsMany = payload["multi"]?.boolValue == true
        let offered = Set((payload["suggested"]?.arrayValue ?? []).compactMap(\.stringValue))
        let suggested = options.map(\.id).filter(offered.contains)
        return .choice(SetupChoice(
            options: options, allowsMany: allowsMany, allowsFreeText: payload["allow_free_text"]?.boolValue == true,
            suggested: allowsMany || suggested.count == 1 ? suggested : []))
    }

    private static func isOptionID(_ id: String) -> Bool {
        id.range(of: #"\A[a-z0-9][a-z0-9_.:-]{0,63}\z"#, options: .regularExpression) != nil
    }

    private static func command(_ payload: [String: JSONValue]) -> SetupAsk? {
        guard only(payload, ["command", "description", "policy_class", "policy_outcome"]),
              let detail = optionalText(payload["description"], 300),
              let raw = payload["command"]?.arrayValue else { return nil }
        let arguments = raw.compactMap(\.stringValue)
        guard arguments.count == raw.count else { return nil }
        let isWhole = !arguments.isEmpty && !arguments.contains { $0.hasSuffix("...[truncated]") }
        let outcome = payload["policy_outcome"]
        let isAllowed = outcome == nil || outcome?.stringValue.map { $0 != "blocked" } == true
        return .command(SetupCommand(
            line: arguments.map(SetupText.shellWord).joined(separator: " "), detail: detail,
            mayConfirm: isWhole && isAllowed))
    }

    private static func connectionTest(_ payload: [String: JSONValue]) -> SetupAsk? {
        guard only(payload, ["target", "step_id", "credential_ref"]), let target = payload["target"],
              target.isObject else { return nil }
        let name = text(target["name"], 200) ?? ""
        let shown = name.isEmpty ? text(target["id"], 200) ?? "" : name
        return shown.isEmpty ? nil : .connectionTest(target: shown)
    }

    private static func upload(_ payload: [String: JSONValue]) -> SetupAsk? {
        guard only(payload, ["purpose", "accept", "max_bytes", "multiple"]), isFlag(payload["multiple"]),
              let maxBytes = payload["max_bytes"]?.intValue, maxBytes > 0 else { return nil }
        var accept: [String] = []
        if let raw = payload["accept"], raw != .null {
            guard let entries = raw.arrayValue else { return nil }
            accept = entries.compactMap(\.stringValue)
            guard accept.count == entries.count, accept.allSatisfy({
                $0.range(of: #"\A[A-Za-z0-9_.+*/-]{1,100}\z"#, options: .regularExpression) != nil
            }) else { return nil }
        }
        return .upload(SetupUpload(accept: accept, maxBytes: maxBytes, allowsMany: payload["multiple"]?.boolValue == true))
    }

    private static func words(_ ask: SetupAsk?, _ result: [String: JSONValue]?) -> SetupAnswerWords? {
        guard case .choice(let choice)? = ask, let result else { return nil }
        let ids = Set((result["selected"]?.arrayValue ?? []).compactMap(\.stringValue))
        let picked = choice.options.filter { ids.contains($0.id) }.map(\.label)
        let typed = text(result["free_text"], maxFreeTextLength) ?? ""
        return picked.isEmpty && typed.isEmpty ? nil : SetupAnswerWords(picked: picked, text: typed)
    }
}

/// Answer of `GET /workspaces/{id}/actions`.
public struct SetupActionList: Decodable, Equatable, Sendable {
    public let actions: [SetupAction]
    /// The chat has older cards that this answer leaves out.
    public let truncated: Bool

    enum CodingKeys: String, CodingKey { case actions, truncated }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        actions = try container.decode([SetupAction].self, forKey: .actions)
        truncated = container.readable(Bool.self, .truncated) == true
    }
}

/// An answer in the card kind's own shape. It never holds a secret field.
public enum SetupResponse: Encodable, Equatable, Sendable {
    case choice(selected: [String], freeText: String?)
    case command(confirm: Bool)
    case connectionTest
    case upload(files: [String])

    /// The most the answer may weigh.
    public static let maxBytes = 8 * 1024

    private enum Root: String, CodingKey { case response }
    private enum Fields: String, CodingKey {
        case selected, decision, files
        case freeText = "free_text"
    }

    public func encode(to encoder: Encoder) throws {
        var root = encoder.container(keyedBy: Root.self)
        var fields = root.nestedContainer(keyedBy: Fields.self, forKey: .response)
        switch self {
        case .choice(let selected, let freeText):
            if !selected.isEmpty { try fields.encode(selected, forKey: .selected) }
            if let freeText, !freeText.isEmpty { try fields.encode(freeText, forKey: .freeText) }
        case .command(let confirm):
            try fields.encode(confirm ? "confirm" : "cancel", forKey: .decision)
        case .connectionTest:
            break
        case .upload(let files):
            try fields.encode(files, forKey: .files)
        }
    }
}

/// The chat turn that hands a card's stored answer to the agent that asked.
public struct SetupContinuation: Decodable, Equatable, Sendable {
    public let sessionKey: String
    public let agentKey: String
    public let actionID: String

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case agentKey = "agent_key"
        case actionID = "setup_action_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = try container.decodeID(.sessionKey)
        agentKey = try container.decodeID(.agentKey)
        actionID = try container.decodeID(.actionID)
    }
}

/// Answer of `POST /workspaces/{id}/actions/{action_id}/respond`.
public struct SetupRespondResult: Decodable, Equatable, Sendable {
    public let action: SetupAction
    /// This answer was stored before; nothing was done again.
    public let replayed: Bool
    public let continuation: SetupContinuation?

    enum CodingKeys: String, CodingKey { case action, replayed, continuation }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        action = try container.decode(SetupAction.self, forKey: .action)
        replayed = try container.decode(Bool.self, forKey: .replayed)
        continuation = container.readable(SetupContinuation.self, .continuation)
    }
}

/// A card's words as this app shows them.
enum SetupText {
    /// Without characters that hide or reorder text; line breaks stay.
    static func clean(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            switch scalar {
            case "\n", "\r", "\u{2028}", "\u{2029}": scalars.append("\n")
            case "\t": scalars.append(" ")
            default:
                if !ChatFileSafety.isUnsafeInText(scalar) { scalars.append(scalar) }
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Characters a person could not see: controls, format characters, line breaks and blanks
    /// that are drawn as nothing.
    private static func isUnseen(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800
        }
    }

    private static let plain = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_@%+=:,./-".unicodeScalars)

    /// One argument as a shell would take it, with every unseen character spelled out.
    static func shellWord(_ argument: String) -> String {
        let scalars = argument.unicodeScalars
        if !scalars.isEmpty, scalars.allSatisfy(plain.contains) { return argument }
        if !scalars.contains(where: isUnseen) {
            return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        // The argument's own backslashes are doubled, so none reads as one of the escapes.
        var shown = ""
        for scalar in scalars {
            if scalar == "\\" {
                shown += "\\\\"
            } else if scalar == "'" {
                shown += "\\'"
            } else if isUnseen(scalar) {
                for unit in String(scalar).utf16 {
                    let hex = String(unit, radix: 16)
                    shown += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                }
            } else {
                shown.unicodeScalars.append(scalar)
            }
        }
        return "$'\(shown)'"
    }
}
