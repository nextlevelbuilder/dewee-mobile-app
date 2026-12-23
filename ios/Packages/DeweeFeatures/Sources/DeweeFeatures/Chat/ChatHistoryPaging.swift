import DeweeCore

/// Follows a chat's history forward. A cursor is opaque: it is sent back unchanged and compared,
/// never read as a number. The end is a page whose next cursor does not move on.
struct ChatHistoryPaging {
    /// The cursor to ask with; nil asks from the start.
    private(set) var cursor: String?
    private var asked: Set<String> = []

    init(from cursor: String? = nil) {
        // An empty cursor names no position.
        self.cursor = cursor.flatMap { $0.isEmpty ? nil : $0 }
        if let cursor = self.cursor { asked.insert(cursor) }
    }

    /// Takes in a page and returns whether another one is to be read. A cursor already asked for is
    /// never asked for again, so an answer that goes back cannot loop.
    mutating func advance(past page: ChatHistoryPage) -> Bool {
        let next = page.nextCursor
        guard !next.isEmpty, next != page.cursor, asked.insert(next).inserted else { return false }
        cursor = next
        return true
    }
}
