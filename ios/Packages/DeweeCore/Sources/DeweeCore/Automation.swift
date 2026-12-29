import Foundation

/// The workspace's background work from `GET /workspaces/{id}/automation/status`, and the answer of
/// pausing or resuming it, which carries no `running` and no `spend`. Counts, times and money only.
public struct AutomationState: Decodable, Equatable, Sendable {
    public struct Totals: Equatable, Sendable {
        public let paused: Int
        public let failed: Int
        public let restored: Int
        public let skippedModified: Int
        public let restoreFailed: Int
    }

    public struct Category: Equatable, Sendable {
        /// The server's name for it; the set may grow.
        public let name: String
        public let running: Int
        public let paused: Int
        public let cancelled: Int
    }

    /// The daily spending limit. A limit that could not be read is never shown as "no limit".
    public enum DailyCap: Equatable, Sendable {
        case limit(Double)
        case unlimited
        case unknown
    }

    public struct Spend: Equatable, Sendable {
        public let todayUSD: Double?
        public let dailyCap: DailyCap
        /// Work is held because the daily limit is reached; resuming is refused.
        public let budgetPaused: Bool

        public init(todayUSD: Double?, dailyCap: DailyCap, budgetPaused: Bool) {
            self.todayUSD = todayUSD
            self.dailyCap = dailyCap
            self.budgetPaused = budgetPaused
        }
    }

    /// A pause of the whole workspace is in force, apart from the spending limit.
    public let active: Bool
    public let pausedAt: Date?
    /// Something could not be paused, or restored after a resume.
    public let partialFailure: Bool
    /// What the server says this person may do. It checks again on every write.
    public let canManage: Bool
    public let totals: Totals
    /// Sorted by name.
    public let categories: [Category]
    public let running: Int?
    public let spend: Spend?

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        active = try container.decode(Bool.self, forKey: .active)
        canManage = try container.decode(Bool.self, forKey: .canManage)
        pausedAt = container.readable(RelayTime.self, .pausedAt)?.date
        partialFailure = container.readable(Bool.self, .partialFailure) ?? false
        let fields = container.readable(JSONValue.self, .totals)
        func count(_ value: JSONValue?) -> Int { max(0, value?.intValue ?? 0) }
        totals = Totals(
            paused: count(fields?["paused"]), failed: count(fields?["failed"]), restored: count(fields?["restored"]),
            skippedModified: count(fields?["skipped_modified"]), restoreFailed: count(fields?["restore_failed"]))
        categories = (container.readable([String: JSONValue].self, .categories) ?? [:]).map { name, row in
            Category(name: name, running: count(row["running"]), paused: count(row["paused"]), cancelled: count(row["cancelled"]))
        }.sorted { $0.name < $1.name }
        running = container.readable(Int.self, .running).map { max(0, $0) }
        spend = container.readable(JSONValue.self, .spend).flatMap { spend in
            guard spend.isObject else { return nil }
            let cap: DailyCap
            if spend["cap_known"]?.boolValue != true {
                cap = .unknown
            } else if let limit = spend["daily_cap_usd"]?.numberValue, limit >= 0 {
                cap = .limit(limit)
            } else if spend["daily_cap_usd"] == .null {
                cap = .unlimited
            } else {
                cap = .unknown
            }
            return Spend(
                todayUSD: spend["today_usd"]?.numberValue.flatMap { $0 >= 0 ? $0 : nil }, dailyCap: cap,
                budgetPaused: spend["budget_paused"]?.boolValue ?? false)
        }
    }

    enum CodingKeys: String, CodingKey {
        case active
        case pausedAt = "paused_at"
        case partialFailure = "partial_failure"
        case canManage = "can_manage"
        case totals, categories, running, spend
    }
}

/// Who the workspace's Super Agent sends data to, as names for a consent screen. Absent from the
/// server means the app names nobody.
public struct AIProcessor: Decodable, Equatable, Sendable {
    public let name: String
    /// Other companies the same data can go to when the first cannot answer.
    public let fallbackNames: [String]
    /// Data can also go to a provider the answer cannot name, so the names are not the whole list.
    public let otherProviders: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case fallbackNames = "fallback_names"
        case otherProviders = "other_providers"
    }

    public init(name: String, fallbackNames: [String] = [], otherProviders: Bool = false) {
        self.name = name
        self.fallbackNames = fallbackNames
        self.otherProviders = otherProviders
    }

    /// A list of fallbacks that cannot be read refuses the whole value: naming one company while
    /// hiding the others would mislead.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeID(.name)
        fallbackNames = try container.decodeIfPresent([String].self, forKey: .fallbackNames)?
            .filter { !$0.isEmpty } ?? []
        // Anything but an absence or `false` is read as "there are others": the list is never called complete.
        let others = try container.decodeIfPresent(JSONValue.self, forKey: .otherProviders)
        otherProviders = others.map { $0 != .null && $0.boolValue != false } ?? false
    }
}
