import Foundation

/// Unsent chat drafts, one per chat, kept across relaunch and process death.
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

    /// The keys that hold a draft and start with `prefix` (for example every draft of one
    /// workspace), sorted so callers pick the same one every time.
    public func keys(withPrefix prefix: String) -> [String] {
        lock.withLock { drafts.keys.filter { $0.hasPrefix(prefix) }.sorted() }
    }

    /// Saves (or, for blank text, removes) a draft and writes it through at once.
    public func setDraft(_ text: String, for key: String) {
        lock.withLock {
            let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if blank {
                guard drafts.removeValue(forKey: key) != nil else { return }
            } else {
                guard drafts[key] != text else { return }
                drafts[key] = text
            }
            persist()
        }
    }

    /// Moves a draft to a new key (a new chat that just received its session key).
    public func moveDraft(from old: String, to new: String) {
        lock.withLock {
            guard let text = drafts.removeValue(forKey: old) else { return }
            drafts[new] = text
            persist()
        }
    }

    public func removeAll(where predicate: (String) -> Bool) {
        lock.withLock {
            let before = drafts.count
            drafts = drafts.filter { !predicate($0.key) }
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
