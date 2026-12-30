import DeweeCore
import DeweeFeatures
import SwiftUI

/// What the workspace spent, what was used today and which limits apply. Nothing here buys anything;
/// owners and admins change spend caps.
struct UsageScreen: View {
    let open: OpenWorkspace

    var body: some View {
        let store = open.store { UsageStore($0) }
        ScreenList {
            SpendSection(store: store)
            AgentSpendSection(store: store)
            TodaySections(store: store)
            CapsSection(store: store, open: open)
        }
        .refreshable { await store.refresh() }
        .task(id: ObjectIdentifier(store)) {
            if store.report.value == nil { await store.refresh() }
        }
    }
}

private struct SpendSection: View {
    let store: UsageStore

    var body: some View {
        Section {
            Picker("Period", selection: period) {
                ForEach(UsagePeriod.allCases) { period in
                    Text(period.label).tag(period)
                }
            }
            .pickerStyle(.segmented)
            LiveReadRows(read: store.report) { report in
                SpendRows(report: report, monthlyCapUSD: store.monthlyCapUSD)
            }
        } footer: {
            footer.footerNote()
        }
    }

    private var period: Binding<UsagePeriod> {
        Binding(get: { store.period }, set: { period in Task { await store.show(period) } })
    }

    @ViewBuilder private var footer: some View {
        if let report = store.report.value {
            VStack(alignment: .leading, spacing: 4) {
                if report.costProvenance.status == "estimated" {
                    Text("Costs are estimates. Your AI provider's bill is what counts.")
                }
                if let date = report.dataThrough?.date {
                    Text("Data through \(MoreFormat.utc(date)) UTC.")
                }
            }
        }
    }
}

private struct SpendRows: View {
    let report: UsageReport
    let monthlyCapUSD: Double?

    var body: some View {
        LabeledContent("Spent", value: MoreFormat.money(report.totalCost, report.currency))
        if let monthlyCapUSD {
            LabeledContent("Monthly cap", value: MoreFormat.money(monthlyCapUSD, "USD"))
        }
        LabeledContent("Requests", value: MoreFormat.count(report.totalRequests))
        LabeledContent("Input tokens", value: MoreFormat.count(report.totalInputTokens))
        LabeledContent("Output tokens", value: MoreFormat.count(report.totalOutputTokens))
    }
}

private struct AgentSpendSection: View {
    let store: UsageStore

    var body: some View {
        if let report = store.report.value {
            Section("Spend by agent") {
                if let lines = store.spendByAgent {
                    if lines.isEmpty { EmptyNote(title: "No spend recorded for this period.") }
                    ForEach(lines) { line in
                        LabeledContent {
                            Text(verbatim: MoreFormat.money(line.cost, report.currency))
                        } label: {
                            Text(verbatim: name(of: line))
                            Text("Requests: \(MoreFormat.count(line.requests))")
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    EmptyNote(title: "Your server didn't report spend by agent.")
                }
            }
        }
    }

    private func name(of line: UsageStore.SpendLine) -> String {
        if let name = line.agentName { return name }
        return line.id.isEmpty
            ? String(localized: "Not from an agent") : String(localized: "An agent that isn't in your list")
    }
}

private struct TodaySections: View {
    let store: UsageStore
    @Environment(\.theme) private var theme

    var body: some View {
        Section("Today") {
            LiveReadRows(read: store.quota) { quota in
                LabeledContent("Requests", value: MoreFormat.count(quota.requestsToday))
                LabeledContent("Input tokens", value: MoreFormat.count(quota.inputTokensToday))
                LabeledContent("Output tokens", value: MoreFormat.count(quota.outputTokensToday))
                LabeledContent("People", value: MoreFormat.count(quota.uniqueUsersToday))
                if !quota.enabled {
                    Text("No limits per person are set.").foregroundStyle(theme.inkSecondary)
                }
            }
        }
        if let quota = store.quota.value, quota.enabled, !quota.entries.isEmpty {
            Section("Limits per person") {
                ForEach(Array(quota.entries.enumerated()), id: \.offset) { index, entry in
                    AllowanceRow(number: index + 1, entry: entry)
                }
            }
        }
    }
}

private struct AllowanceRow: View {
    let number: Int
    let entry: UsageQuota.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Person \(number)").font(.body.weight(.medium))
            line("This hour", entry.hour)
            line("This day", entry.day)
            line("This week", entry.week)
        }
        .accessibilityElement(children: .combine)
        if let userID = entry.userID, !userID.isEmpty {
            TechnicalDetails(rows: [("User ID", userID)])
        }
    }

    private func line(_ title: LocalizedStringKey, _ allowance: UsageQuota.Allowance) -> some View {
        LabeledContent(title) {
            // The server writes "no limit" as 0.
            if allowance.limit > 0 {
                Text("\(MoreFormat.count(allowance.used)) of \(MoreFormat.count(allowance.limit))")
            } else {
                Text("\(MoreFormat.count(allowance.used)), no limit")
            }
        }
        .font(.callout)
    }
}

private struct CapsSection: View {
    let store: UsageStore
    let open: OpenWorkspace
    @State private var editing: CapEditing?
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Spend caps") {
            if let caps = store.caps {
                LiveReadRows(read: caps) { caps in
                    if caps.policies.isEmpty { EmptyNote(title: "No spend caps are set.") }
                    ForEach(caps.policies) { policy in
                        row(policy, window: caps.window(of: policy))
                    }
                    if mayChange {
                        Button { editing = CapEditing(editor: store.capEditor(nil), name: "") } label: {
                            Label("Add a cap", systemImage: "plus").frame(minHeight: 44)
                        }
                    }
                }
                if store.capWriteState == .scopeRequired, model.asksAtSignIn(.usageWrite) {
                    ExplanationRow(text: "Sign out and sign in again to change budgets.")
                }
            } else {
                EmptyNote(title: "Only a workspace owner or admin can see spend caps.")
            }
        }
        .sheet(item: $editing) { editing in
            StillOpen(open: open) { CapEditSheet(editor: editing.editor, name: editing.name) }
        }
    }

    private var mayChange: Bool { store.capWriteState.isUsable }

    @ViewBuilder private func row(_ policy: UsageCapPolicy, window: UsageCapWindow?) -> some View {
        let row = CapRow(policy: policy, window: window, agentNames: store.agentNames)
        if mayChange, !policy.followsAgentBudget {
            Button { editing = CapEditing(editor: store.capEditor(policy), name: name(of: policy)) } label: {
                row.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Changes or deletes this cap"))
        } else {
            row
            if mayChange {
                Text("This cap follows an agent's monthly budget. Change it on the agent.").footerNote()
            }
        }
    }

    /// What a cap is called when it is changed or deleted: its window, what it covers and its limit.
    private func name(of policy: UsageCapPolicy) -> String {
        let scopes = policy.scopes(agentNames: store.agentNames).map(UsageWords.scope).joined(separator: ", ")
        var limits: [String] = []
        if let cost = policy.maxCostUSD { limits.append(MoreFormat.money(cost, "USD")) }
        if let tokens = policy.maxTokens { limits.append(String(localized: "\(MoreFormat.count(tokens)) tokens")) }
        return ([UsageWords.window(policy.window), scopes] + limits).joined(separator: " · ")
    }
}

private struct CapEditing: Identifiable {
    let id = UUID()
    let editor: SpendCapEditor
    let name: String
}

private struct CapRow: View {
    let policy: UsageCapPolicy
    let window: UsageCapWindow?
    let agentNames: [String: String]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(verbatim: limit)
            } label: {
                Text(verbatim: UsageWords.window(policy.window))
                    .font(.body.weight(.medium))
            }
            Text("For: \(scopes)").foregroundStyle(theme.inkSecondary)
            if policy.enabled {
                use
            } else {
                Text("Off").foregroundStyle(theme.inkSecondary)
            }
            if policy.allowsNothing {
                Text("This cap is 0, so the runs it covers are refused when they would cost money. Once any spend counts against it, free runs can be refused too.")
                    .foregroundStyle(theme.warning)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var use: some View {
        if let window {
            Text("Used: \(amount(cost: window.usedCostUSD, tokens: window.usedTokens)).")
            if window.reservedCostMicros > 0 || window.reservedTokens > 0 {
                Text("Held for runs in progress: \(amount(cost: window.reservedCostMicros / 1_000_000, tokens: window.reservedTokens)).")
            }
            if let end = window.windowEnd.date {
                Text("This window ends \(MoreFormat.utc(end)) UTC.").foregroundStyle(theme.inkSecondary)
            }
        } else {
            Text("Use in this window isn't reported.").foregroundStyle(theme.inkSecondary)
        }
    }

    private var scopes: String {
        policy.scopes(agentNames: agentNames).map(UsageWords.scope).joined(separator: ", ")
    }

    private var limit: String {
        amount(cost: policy.maxCostUSD, tokens: policy.maxTokens)
    }

    /// Only the measures this cap limits.
    private func amount(cost: Double?, tokens: Double?) -> String {
        var parts: [String] = []
        if policy.maxCostUSD != nil, let cost { parts.append(MoreFormat.money(cost, "USD")) }
        if policy.maxTokens != nil, let tokens {
            parts.append(String(localized: "\(MoreFormat.count(tokens)) tokens"))
        }
        return parts.isEmpty ? String(localized: "No limit") : parts.joined(separator: ", ")
    }
}

extension UsagePeriod {
    var label: LocalizedStringKey {
        switch self {
        case .thisMonth: "This month"
        case .lastMonth: "Last month"
        }
    }
}

private enum UsageWords {
    static func window(_ window: String) -> String {
        switch window {
        case "hour": String(localized: "Hourly")
        case "day": String(localized: "Daily")
        case "week": String(localized: "Weekly")
        case "month": String(localized: "Monthly")
        default: String(localized: "Per \(window.plainLine)")
        }
    }

    static func scope(_ scope: UsageCapScope) -> String {
        switch scope {
        case .workspace: String(localized: "the whole workspace")
        case .agent(let name): name ?? String(localized: "one agent")
        case .providerConnection: String(localized: "one provider connection")
        case .providerType(let name): String(localized: "\(name) models")
        case .model(let name): String(localized: "model \(name)")
        case .runs(let origin): runs(origin)
        }
    }

    private static func runs(_ origin: String) -> String {
        switch origin {
        case "interactive": String(localized: "interactive runs")
        case "proactive": String(localized: "proactive agent runs")
        case "cron": String(localized: "scheduled runs")
        case "workflow": String(localized: "workflow runs")
        case "event": String(localized: "event-triggered runs")
        default: String(localized: "\(origin) runs")
        }
    }
}
