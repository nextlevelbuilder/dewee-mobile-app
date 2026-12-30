import Foundation

/// Answer of `GET /workspaces/{id}/usage`. Costs are in `currency`.
public struct UsageReport: Decodable, Equatable, Sendable {
    /// Where the costs come from, so a screen never shows an estimate as billed.
    public struct CostProvenance: Decodable, Equatable, Sendable {
        public let status: String
        public let currency: String
    }

    public struct Point: Decodable, Equatable, Sendable {
        public let bucketTime: RelayTime
        public let inputTokens: Double
        public let outputTokens: Double
        public let cacheReadTokens: Double
        public let cacheCreateTokens: Double
        public let thinkingTokens: Double
        public let totalCost: Double
        public let requestCount: Double
        public let llmCallCount: Double
        public let toolCallCount: Double
        public let errorCount: Double
        public let uniqueUsers: Double
        public let averageDurationMS: Double
        public let averageTimeToFirstTokenMS: Double
        public let timeToFirstTokenCount: Double

        enum CodingKeys: String, CodingKey {
            case bucketTime = "bucket_time"
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case cacheCreateTokens = "cache_create_tokens"
            case thinkingTokens = "thinking_tokens"
            case totalCost = "total_cost"
            case requestCount = "request_count"
            case llmCallCount = "llm_call_count"
            case toolCallCount = "tool_call_count"
            case errorCount = "error_count"
            case uniqueUsers = "unique_users"
            case averageDurationMS = "avg_duration_ms"
            case averageTimeToFirstTokenMS = "avg_ttft_ms"
            case timeToFirstTokenCount = "ttft_count"
        }
    }

    public struct BreakdownRow: Decodable, Equatable, Identifiable, Sendable {
        public let key: String
        public let inputTokens: Double
        public let outputTokens: Double
        public let cacheReadTokens: Double
        public let cacheCreateTokens: Double
        public let totalCost: Double
        public let requestCount: Double
        public let llmCallCount: Double
        public let toolCallCount: Double
        public let errorCount: Double
        public let averageDurationMS: Double

        public var id: String { key }

        enum CodingKeys: String, CodingKey {
            case key
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case cacheCreateTokens = "cache_create_tokens"
            case totalCost = "total_cost"
            case requestCount = "request_count"
            case llmCallCount = "llm_call_count"
            case toolCallCount = "tool_call_count"
            case errorCount = "error_count"
            case averageDurationMS = "avg_duration_ms"
        }
    }

    public let from: String
    public let to: String
    public let currency: String
    public let costProvenance: CostProvenance
    public let breakdownGroupBy: String
    /// Usage after this time is not counted yet; nil when the server does not say.
    public let dataThrough: RelayTime?
    public let totalInputTokens: Double
    public let totalOutputTokens: Double
    public let totalCacheReadTokens: Double
    public let totalCacheCreateTokens: Double
    public let totalThinkingTokens: Double
    public let totalCost: Double
    public let totalRequests: Double
    public let totalLLMCalls: Double
    public let totalToolCalls: Double
    public let totalErrors: Double
    public let averageDurationMS: Double
    public let averageTimeToFirstTokenMS: Double
    public let timeToFirstTokenCount: Double
    public let series: [Point]
    public let breakdown: [BreakdownRow]

    enum CodingKeys: String, CodingKey {
        case from, to, currency, series, breakdown
        case costProvenance = "cost_provenance"
        case breakdownGroupBy = "breakdown_group_by"
        case dataThrough = "data_through"
        case totalInputTokens = "total_input_tokens"
        case totalOutputTokens = "total_output_tokens"
        case totalCacheReadTokens = "total_cache_read_tokens"
        case totalCacheCreateTokens = "total_cache_create_tokens"
        case totalThinkingTokens = "total_thinking_tokens"
        case totalCost = "total_cost"
        case totalRequests = "total_requests"
        case totalLLMCalls = "total_llm_calls"
        case totalToolCalls = "total_tool_calls"
        case totalErrors = "total_errors"
        case averageDurationMS = "avg_duration_ms"
        case averageTimeToFirstTokenMS = "avg_ttft_ms"
        case timeToFirstTokenCount = "ttft_count"
    }
}

public enum UsageGrouping: String, CaseIterable, Sendable {
    case agent, provider, model, channel
}

/// A spending or token limit.
public struct UsageCapPolicy: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let agentID: String?
    public let providerID: String?
    public let providerType: String?
    public let modelID: String?
    public let runOrigin: String?
    public let window: String
    public let maxTokens: Double?
    public let maxCostMicros: Double?
    public let source: String
    public let enabled: Bool
    public let priority: Double
    public let createdAt: RelayTime
    public let updatedAt: RelayTime

    enum CodingKeys: String, CodingKey {
        case id, window, source, enabled, priority
        case agentID = "agent_id"
        case providerID = "provider_id"
        case providerType = "provider_type"
        case modelID = "model_id"
        case runOrigin = "run_origin"
        case maxTokens = "max_tokens"
        case maxCostMicros = "max_cost_micros"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    /// The limit in US dollars, when it is a cost limit.
    public var maxCostUSD: Double? { maxCostMicros.map { $0 / 1_000_000 } }

    /// The server keeps this cap from an agent's monthly budget and refuses a change to it.
    public var followsAgentBudget: Bool { source == "agent_budget_monthly_cents" }

    /// The limit covers the whole workspace, not one agent, provider, model or kind of run.
    public var coversWholeWorkspace: Bool {
        [agentID, providerID, providerType, modelID, runOrigin].allSatisfy { ($0 ?? "").isEmpty }
    }
}

/// What a limit's current window has used.
public struct UsageCapWindow: Decodable, Equatable, Sendable {
    public let policyID: String
    public let windowStart: RelayTime
    public let windowEnd: RelayTime
    public let usedTokens: Double
    public let reservedTokens: Double
    public let usedCostMicros: Double
    public let reservedCostMicros: Double

    enum CodingKeys: String, CodingKey {
        case policyID = "policy_id"
        case windowStart = "window_start"
        case windowEnd = "window_end"
        case usedTokens = "used_tokens"
        case reservedTokens = "reserved_tokens"
        case usedCostMicros = "used_cost_micros"
        case reservedCostMicros = "reserved_cost_micros"
    }

    public var usedCostUSD: Double { usedCostMicros / 1_000_000 }
}

/// Answer of `GET /workspaces/{id}/usage/caps`.
public struct UsageCaps: Decodable, Equatable, Sendable {
    public let policies: [UsageCapPolicy]
    public let utilization: [UsageCapWindow]

    /// The lowest enabled monthly cost limit on the whole workspace.
    public var monthlyWorkspaceCap: UsageCapPolicy? {
        policies
            .filter { $0.enabled && $0.window == "month" && $0.coversWholeWorkspace && $0.maxCostMicros != nil }
            .min { ($0.maxCostMicros ?? 0) < ($1.maxCostMicros ?? 0) }
    }

    public func window(of policy: UsageCapPolicy) -> UsageCapWindow? {
        utilization.first { $0.policyID == policy.id }
    }
}

/// Answer of `GET /workspaces/{id}/usage/quota`.
public struct UsageQuota: Decodable, Equatable, Sendable {
    public struct Allowance: Decodable, Equatable, Sendable {
        public let used: Double
        public let limit: Double
    }

    public struct Entry: Decodable, Equatable, Sendable {
        /// Random for each answer; not an identity.
        public let reference: String
        /// Present only when the reader may see members.
        public let userID: String?
        public let hour: Allowance
        public let day: Allowance
        public let week: Allowance

        enum CodingKeys: String, CodingKey {
            case hour, day, week
            case reference = "ref"
            case userID = "user_id"
        }
    }

    public let enabled: Bool
    public let requestsToday: Double
    public let inputTokensToday: Double
    public let outputTokensToday: Double
    public let costToday: Double
    public let uniqueUsersToday: Double
    public let entries: [Entry]

    enum CodingKeys: String, CodingKey {
        case enabled, entries
        case requestsToday = "requests_today"
        case inputTokensToday = "input_tokens_today"
        case outputTokensToday = "output_tokens_today"
        case costToday = "cost_today"
        case uniqueUsersToday = "unique_users_today"
    }
}

/// The windows a new cap can count over.
public enum UsageCapWindowLength: String, Encodable, CaseIterable, Sendable {
    case hour, day, week, month
}

/// A new cap on the whole workspace: the body of `POST …/usage/caps`. A limit left out is no limit;
/// at least one is needed.
public struct UsageCapInput: Encodable, Equatable, Sendable {
    public let window: UsageCapWindowLength
    public let maxTokens: Int64?
    /// Millionths of a US dollar.
    public let maxCostMicros: Int64?
    public let enabled: Bool

    enum CodingKeys: String, CodingKey {
        case window, enabled
        case maxTokens = "max_tokens"
        case maxCostMicros = "max_cost_micros"
    }

    public init(window: UsageCapWindowLength, maxTokens: Int64?, maxCostMicros: Int64?, enabled: Bool) {
        self.window = window
        self.maxTokens = maxTokens
        self.maxCostMicros = maxCostMicros
        self.enabled = enabled
    }
}

/// A change of a cap: the body of `PATCH …/usage/caps/{policyId}`. Only what is set is sent. What the
/// cap applies to is never changed here.
public struct UsageCapPatch: Encodable, Equatable, Sendable {
    /// A limit to write; `clear` removes it, sent as null.
    public enum Limit: Equatable, Sendable {
        case clear
        case set(Int64)
    }

    public var maxTokens: Limit?
    public var maxCostMicros: Limit?
    public var enabled: Bool?

    enum CodingKeys: String, CodingKey {
        case enabled
        case maxTokens = "max_tokens"
        case maxCostMicros = "max_cost_micros"
    }

    public init(maxTokens: Limit? = nil, maxCostMicros: Limit? = nil, enabled: Bool? = nil) {
        self.maxTokens = maxTokens
        self.maxCostMicros = maxCostMicros
        self.enabled = enabled
    }

    public var isEmpty: Bool { maxTokens == nil && maxCostMicros == nil && enabled == nil }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        for (limit, key) in [(maxTokens, CodingKeys.maxTokens), (maxCostMicros, .maxCostMicros)] {
            switch limit {
            case .clear: try container.encodeNil(forKey: key)
            case .set(let value): try container.encode(value, forKey: key)
            case nil: break
            }
        }
        try container.encodeIfPresent(enabled, forKey: .enabled)
    }
}

/// `{"policy": …}`, the answer of adding or changing a cap.
public struct UsageCapWriteResult: Decodable, Equatable, Sendable {
    public let policy: UsageCapPolicy
}

/// The answer of removing a cap.
public struct UsageCapDeleteResult: Decodable, Equatable, Sendable {
    public let status: String

    enum CodingKeys: String, CodingKey { case status }

    /// Only `deleted` says the cap is gone; any other answer leaves the removal unconfirmed.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        guard status == "deleted" else {
            throw DecodingError.dataCorruptedError(forKey: .status, in: container, debugDescription: "not deleted")
        }
    }
}
