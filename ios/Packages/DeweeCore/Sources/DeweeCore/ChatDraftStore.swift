import Foundation

/// A message that went from the composer to the relay and whose outcome is not known yet.
public struct SentTurn: Codable, Equatable, Sendable {
    public let text: String
    /// How many of the person's messages the chat held before it, so its history can tell whether
    /// this one was stored.
    public let messagesBefore: Int
    /// True once it is certain that the relay did not take it.
    public var neverLeft: Bool

    public init(text: String, messagesBefore: Int, neverLeft: Bool = false) {
        self.text = text
        self.messagesBefore = messagesBefore
        self.neverLeft = neverLeft
    }
}

/// Unsent chat drafts, one per chat, kept across relaunch and process death, and beside each the
/// message being sent (`SentTurn`), so text that left the composer is not lost before the Gateway is
/// known to hold it.
///
/// Stored as one small JSON file in the app's own Application Support directory with complete file
/// protection (unreadable while the device is locked), excluded from backup. Drafts are never sent
/// anywhere by this store. A chat's key embeds its owner, so a draft of one account's chat cannot
/// surface in another account's chat; `removeAll(where:)` clears drafts that are not
/// bound to a chat (a new chat not yet started) when someone signs out.
public final class ChatDraftStore: @unchecked Sendable {
    // @unchecked: `drafts` is guarded by `lock`; file writes happen under the same lock.
    private let lock = NSLock()
    private var drafts: [String: String]
    private let fileURL: URL?

    /// - Parameter fileURL: nil keeps drafts in memory only.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            drafts = decoded
        } else {
            drafts = [:]
        }
    }

    /// `Application Support/Dewee/chat-drafts.json`.
    public static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        guard let base = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return nil
        }
        return base.appendingPathComponent("Dewee", isDirectory: true).appendingPathComponent("chat-drafts.json")
    }

    /// The key of a draft: the workspace and the chat (its session key, or a local id before the
    /// chat has one).
    public static func key(workspaceID: String, chat: String) -> String {
        "\(workspaceID)\u{1F}\(chat)"
    }

    public func draft(for key: String) -> String {
        lock.withLock { drafts[key] ?? "" }
    }

    /// The keys that hold a draft or a sent message and start with `prefix` (for example every draft
    /// of one workspace), sorted so callers pick the same one every time.
    public func keys(withPrefix prefix: String) -> [String] {
        lock.withLock { Set(drafts.keys.map(Self.chatKey)).filter { $0.hasPrefix(prefix) }.sorted() }
    }

    /// Saves (or, for blank text, removes) a draft and writes it through at once.
    public func setDraft(_ text: String, for key: String) {
        lock.withLock { if put(text, for: key) { persist() } }
    }

    /// Whether this changed anything. The lock is held.
    private func put(_ text: String, for key: String) -> Bool {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return drafts.removeValue(forKey: key) != nil }
        guard drafts[key] != text else { return false }
        drafts[key] = text
        return true
    }

    /// Moves a draft and a sent message to a new key (a new chat that just received its session key).
    public func moveDraft(from old: String, to new: String) {
        lock.withLock {
            let draft = drafts.removeValue(forKey: old)
            let turn = drafts.removeValue(forKey: Self.turnKey(old))
            if let draft { drafts[new] = draft }
            if let turn { drafts[Self.turnKey(new)] = turn }
            if draft != nil || turn != nil { persist() }
        }
    }

    // MARK: Sent messages

    /// The chat's message of unknown outcome, if one was sent and never settled.
    public func sentTurn(for key: String) -> SentTurn? {
        lock.withLock { drafts[Self.turnKey(key)] }.flatMap { try? JSONDecoder().decode(SentTurn.self, from: Data($0.utf8)) }
    }

    /// Saves `turn` and what is left in the composer in one write, so neither is lost between the two.
    public func beginTurn(_ turn: SentTurn, for key: String, draft: String) {
        guard let saved = try? JSONEncoder().encode(turn) else { return }
        lock.withLock {
            drafts[Self.turnKey(key)] = String(decoding: saved, as: UTF8.self)
            _ = put(draft, for: key)
            persist()
        }
    }

    /// Forgets the sent message; `draft` is the composer text from then on.
    public func endTurn(for key: String, draft: String) {
        lock.withLock {
            let ended = drafts.removeValue(forKey: Self.turnKey(key)) != nil
            if put(draft, for: key) || ended { persist() }
        }
    }

    private static let turnMark = "\u{1F}sent"
    private static func turnKey(_ key: String) -> String { key + turnMark }
    /// The chat an entry belongs to, whether it is a draft or a sent message.
    private static func chatKey(_ entry: String) -> String {
        entry.hasSuffix(turnMark) ? String(entry.dropLast(turnMark.count)) : entry
    }

    /// Removes the draft and the sent message of every chat whose key matches.
    public func removeAll(where predicate: (String) -> Bool) {
        lock.withLock {
            let before = drafts.count
            drafts = drafts.filter { !predicate(Self.chatKey($0.key)) }
            if drafts.count != before { persist() }
        }
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(drafts)
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: fileURL, options: [.atomic])
            #endif
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            // A draft that cannot be written stays in memory for this run; nothing is lost from the
            // composer, and the next successful write stores it.
        }
    }
}
