import Foundation

/// A message that went from the composer to the relay and is not settled: its outcome is unknown, or
/// it is back in the person's hands and still waits for them.
public struct SentTurn: Codable, Equatable, Identifiable, Sendable {
    public enum Standing: String, Codable, Sendable {
        /// It may have arrived; the chat's history decides.
        case undecided
        /// It is certain that the chat does not have it.
        case notSent
        /// It may have started a chat this device never learned the name of, so no history can decide.
        case unnamed
    }

    public let id: String
    public let text: String
    /// How many of the person's messages the chat's history held before it, so the history can tell
    /// whether this one was stored.
    public let messagesBefore: Int
    /// How many other messages with the same text that history may also hold after those.
    public var sameTextSent: Int
    /// For each other message with another text that history may also hold after those: how far the two
    /// are the same from their start. One the Gateway shortened within that part could be either.
    public var commonStarts: [Int]
    public var standing: Standing

    public init(
        id: String = UUID().uuidString, text: String, messagesBefore: Int, sameTextSent: Int = 0,
        standing: Standing = .undecided
    ) {
        self.id = id
        self.text = text
        self.messagesBefore = messagesBefore
        self.sameTextSent = sameTextSent
        commonStarts = []
        self.standing = standing
    }

    private enum CodingKeys: String, CodingKey { case id, text, messagesBefore, sameTextSent, commonStarts, standing }
    private enum EarlierKeys: String, CodingKey { case neverLeft }

    /// Reads the form of earlier builds as well, which kept one message without an id.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let neverLeft = try decoder.container(keyedBy: EarlierKeys.self).decodeIfPresent(Bool.self, forKey: .neverLeft) ?? false
        text = try values.decode(String.self, forKey: .text)
        messagesBefore = try values.decode(Int.self, forKey: .messagesBefore)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? "earlier"
        sameTextSent = try values.decodeIfPresent(Int.self, forKey: .sameTextSent) ?? 0
        commonStarts = try values.decodeIfPresent([Int].self, forKey: .commonStarts) ?? []
        // A standing this build does not know proves nothing, so history decides.
        standing = try values.decodeIfPresent(String.self, forKey: .standing).map { Standing(rawValue: $0) ?? .undecided }
            ?? (neverLeft ? .notSent : .undecided)
    }
}

/// Unsent chat drafts, one per chat, kept across relaunch and process death, and beside each the
/// messages that were sent and are not settled (`SentTurn`), so text that left the composer is not lost
/// before the Gateway is known to hold it.
///
/// Stored as one small JSON file in the app's own Application Support directory with complete file
/// protection (unreadable while the device is locked), excluded from backup. Drafts are never sent
/// anywhere by this store. A chat's key embeds its owner, so a draft of one account's chat cannot
/// surface in another account's chat; `removeAll(where:)` clears drafts that are not
/// bound to a chat (a new chat not yet started) when someone signs out.
public final class ChatDraftStore: @unchecked Sendable {
    // @unchecked: `drafts` and `isLoaded` are guarded by `lock`; the file is used under the same lock.
    private let lock = NSLock()
    private var drafts: [String: String] = [:]
    /// False while the file is there but cannot be read, as when the device is locked. It is then never
    /// written over, and read as soon as it can be.
    private var isLoaded = false
    private let fileURL: URL?

    /// - Parameter fileURL: nil keeps drafts in memory only.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        locked {}
    }

    /// Runs `body` under the lock, with what the file holds if it can be read by now.
    private func locked<Value>(_ body: () -> Value) -> Value {
        lock.withLock {
            load()
            return body()
        }
    }

    /// The lock is held.
    private func load() {
        guard !isLoaded else { return }
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            isLoaded = true
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else { return }
        isLoaded = true
        let saved = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        // What was written in this run meanwhile is newer.
        drafts.merge(saved) { newer, _ in newer }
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
        locked { drafts[key] ?? "" }
    }

    /// The keys that hold a draft or a sent message and start with `prefix` (for example every draft
    /// of one workspace), sorted so callers pick the same one every time.
    public func keys(withPrefix prefix: String) -> [String] {
        locked { Set(drafts.keys.map(Self.chatKey)).filter { $0.hasPrefix(prefix) }.sorted() }
    }

    /// Saves (or, for blank text, removes) a draft and writes it through at once.
    public func setDraft(_ text: String, for key: String) {
        locked { if put(text, for: key) { persist() } }
    }

    /// Whether this changed anything. The lock is held.
    private func put(_ text: String, for key: String) -> Bool {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return drafts.removeValue(forKey: key) != nil }
        guard drafts[key] != text else { return false }
        drafts[key] = text
        return true
    }

    /// Moves a draft and the sent messages to a new key (a new chat that just received its session key).
    /// What that key holds already stays: the moved draft goes above it, the moved messages after it.
    public func moveDraft(from old: String, to new: String) {
        locked {
            let draft = drafts.removeValue(forKey: old)
            let moved = turns(for: old)
            drafts[Self.turnKey(old)] = nil
            if let draft {
                let there = drafts[new].flatMap { $0 == draft ? nil : $0 }
                drafts[new] = [draft, there].compactMap { $0 }.joined(separator: "\n\n")
            }
            let changed = !moved.isEmpty && put(turns(for: new) + moved, for: new)
            if draft != nil || changed { persist() }
        }
    }

    // MARK: Sent messages

    /// The chat's messages that were sent and are not settled, oldest first.
    public func sentTurns(for key: String) -> [SentTurn] {
        locked { turns(for: key) }
    }

    /// Saves those messages and what is in the composer in one write, so no text is lost between the two.
    public func setSentTurns(_ turns: [SentTurn], for key: String, draft: String) {
        locked {
            let changed = put(turns, for: key)
            if put(draft, for: key) || changed { persist() }
        }
    }

    /// The lock is held. An entry of earlier builds holds one message instead of a list.
    private func turns(for key: String) -> [SentTurn] {
        guard let saved = drafts[Self.turnKey(key)].map({ Data($0.utf8) }) else { return [] }
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([SentTurn].self, from: saved) { return list }
        return (try? decoder.decode(SentTurn.self, from: saved)).map { [$0] } ?? []
    }

    /// Whether this changed anything. The lock is held.
    private func put(_ turns: [SentTurn], for key: String) -> Bool {
        if turns.isEmpty { return drafts.removeValue(forKey: Self.turnKey(key)) != nil }
        guard turns != self.turns(for: key), let saved = try? JSONEncoder().encode(turns) else { return false }
        drafts[Self.turnKey(key)] = String(decoding: saved, as: UTF8.self)
        return true
    }

    private static let turnMark = "\u{1F}sent"
    private static func turnKey(_ key: String) -> String { key + turnMark }
    /// The chat an entry belongs to, whether it is a draft or a sent message.
    private static func chatKey(_ entry: String) -> String {
        entry.hasSuffix(turnMark) ? String(entry.dropLast(turnMark.count)) : entry
    }

    /// Removes the draft and the sent messages of every chat whose key matches. A file that cannot be
    /// read is removed whole: what is to go must not come back later.
    public func removeAll(where predicate: (String) -> Bool) {
        locked {
            let before = drafts.count
            drafts = drafts.filter { !predicate(Self.chatKey($0.key)) }
            if !isLoaded, let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
                isLoaded = true
            }
            if drafts.isEmpty || drafts.count != before { persist() }
        }
    }

    /// The lock is held.
    private func persist() {
        guard let fileURL, isLoaded else { return }
        if drafts.isEmpty {
            // Removing works while the device is locked, writing does not.
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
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
