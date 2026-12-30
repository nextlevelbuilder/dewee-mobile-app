import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// The UTC calendar month a usage screen shows.
public enum UsagePeriod: String, CaseIterable, Hashable, Identifiable, Sendable {
    case thisMonth, lastMonth

    public var id: Self { self }

    /// First instant included, last instant not. Always sent: without a range the server answers
    /// for another period than the screen names.
    public func range(now: Date) -> (from: Date, to: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
        switch self {
        case .thisMonth:
            // Whole seconds, and never an empty range.
            let end = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
            return (start, max(end, start.addingTimeInterval(1)))
        case .lastMonth:
            return (calendar.date(byAdding: .month, value: -1, to: start)!, start)
        }
    }
}

/// What one spend cap applies to, in the parts a screen names.
public enum UsageCapScope: Equatable, Sendable {
    case workspace
    case agent(String?)
    case providerConnection
    case providerType(String)
    case model(String)
    /// Runs started this way, as the server names it.
    case runs(String)
}

extension UsageCapPolicy {
    /// Everything that narrows the cap, or the whole workspace.
    public func scopes(agentNames: [String: String]) -> [UsageCapScope] {
        var scopes: [UsageCapScope] = []
        if let agentID, !agentID.isEmpty { scopes.append(.agent(agentNames[agentID])) }
        if let providerID, !providerID.isEmpty { scopes.append(.providerConnection) }
        if let name = providerType?.plainLine, !name.isEmpty { scopes.append(.providerType(name)) }
        if let name = modelID?.plainLine, !name.isEmpty { scopes.append(.model(name)) }
        if let origin = runOrigin?.plainLine, !origin.isEmpty { scopes.append(.runs(origin)) }
        return scopes.isEmpty ? [.workspace] : scopes
    }

    /// A cap of nothing refuses every run it covers that would cost.
    public var allowsNothing: Bool { enabled && (maxCostMicros == 0 || maxTokens == 0) }
}

/// Spend, today's use and spend caps of the workspace. Nothing here buys anything, and every number is
/// the server's. Owners and admins change caps through `SpendCapEditor`.
@MainActor
@Observable
public final class UsageStore: WorkspaceStore {
    public struct SpendLine: Equatable, Identifiable, Sendable {
        /// The agent's id, or empty for spend outside any agent.
        public let id: String
        /// Nil when the agent is not in the person's list.
        public let agentName: String?
        public let cost: Double
        public let requests: Double
    }

    public private(set) var period: UsagePeriod = .thisMonth
    public private(set) var report: LiveRead<UsageReport>
    public let quota: LiveRead<UsageQuota>
    /// Nil when the person's role may not see spend caps, which is an answer and not a failure.
    public let caps: LiveRead<UsageCaps>?
    private let agents: LiveRead<AgentList>

    private let context: WorkspaceContext
    private let now: @Sendable () -> Date

    public init(_ context: WorkspaceContext, now: @escaping @Sendable () -> Date = { Date() }) {
        self.context = context
        self.now = now
        report = Self.report(.thisMonth, context, now)
        quota = LiveRead(context) { try await $0.relay.usageQuota(workspaceID: $0.workspaceID, tokens: $0.tokens) }
        caps = context.role.mayManageWorkspace
            ? LiveRead(context) { try await $0.relay.usageCaps(workspaceID: $0.workspaceID, tokens: $0.tokens) } : nil
        agents = .agents(in: context)
    }

    private static func report(
        _ period: UsagePeriod, _ context: WorkspaceContext, _ now: @escaping @Sendable () -> Date
    ) -> LiveRead<UsageReport> {
        LiveRead(context) {
            let range = period.range(now: now())
            let format = ISO8601DateFormatter()
            return try await $0.relay.usage(
                workspaceID: $0.workspaceID, from: format.string(from: range.from), to: format.string(from: range.to),
                groupBy: .agent, agentID: nil, tokens: $0.tokens)
        }
    }

    /// Whether this sign-in may change caps here, as the server says it. `unsupported` for a role that
    /// does not see them.
    public var capWriteState: CapabilityState {
        caps == nil ? .unsupported : context.capabilities.state(of: .usage, child: "caps_write")
    }

    /// An editor for a new cap, or for one on the list. The list is read again after each write.
    public func capEditor(_ cap: UsageCapPolicy?) -> SpendCapEditor {
        let caps = caps
        return SpendCapEditor(context, cap: cap) { await caps?.refresh() }
    }

    public func refresh() async {
        async let report: Void = report.refresh()
        async let quota: Void = quota.refresh()
        async let caps: Void? = caps?.refresh()
        async let agents: Void = agents.refresh()
        _ = await (report, quota, caps, agents)
    }

    /// Shows another month. The earlier month's numbers never stand under the new name.
    public func show(_ period: UsagePeriod) async {
        guard period != self.period else { return }
        self.period = period
        report = Self.report(period, context, now)
        await report.refresh()
    }

    /// Late answers are dropped by the context, which is not current any more.
    public func close() {
        report = Self.report(period, context, now)
    }

    public var agentNames: [String: String] {
        let pairs = (agents.value?.agents.items ?? []).map { ($0.id, $0.name.plainLine) }.filter { !$0.1.isEmpty }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// Spend by agent, most first. Nil when the server broke it down by something else, or sent no
    /// lines beside a total that is not zero: neither means that nothing was spent.
    public var spendByAgent: [SpendLine]? {
        guard let report = report.value, report.breakdownGroupBy == UsageGrouping.agent.rawValue,
              !(report.breakdown.isEmpty && report.totalCost > 0) else { return nil }
        let names = agentNames
        return report.breakdown
            .map { SpendLine(id: $0.key, agentName: names[$0.key], cost: $0.totalCost, requests: $0.requestCount) }
            .sorted { $0.cost > $1.cost }
    }

    /// The monthly cap on the whole workspace, only where it can be set against the spend shown:
    /// this month, in the currency caps are in.
    public var monthlyCapUSD: Double? {
        guard period == .thisMonth, report.value?.currency.uppercased() == "USD" else { return nil }
        return caps?.value?.monthlyWorkspaceCap?.maxCostUSD
    }
}
