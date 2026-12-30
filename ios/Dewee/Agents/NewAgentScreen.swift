import DeweeCore
import DeweeFeatures
import SwiftUI

/// Creates an agent from a name and what it is for. The server gives it the workspace's AI model.
struct NewAgentScreen: View {
    let open: OpenWorkspace
    @State private var name = ""
    @State private var about = ""
    @State private var limit = ""
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = open.store { AgentChangeStore($0) }
        Group {
            if store.mayChange {
                form(store)
            } else {
                CapabilityUnavailableView(
                    state: open.context.role.mayManageWorkspace
                        ? open.context.capabilities.state(of: .agents) : .forbidden,
                    isAskedAtSignIn: model.asksAtSignIn(.agents))
            }
        }
        .navigationTitle(agentText("New agent"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.doneCount) { Task { await model.shell?.refresh() } }
    }

    private func form(_ store: AgentChangeStore) -> some View {
        ScreenList {
            AgentChangeRows(store: store, target: .newAgent, open: open)
            Section {
                TextField(agentText("Name"), text: $name)
                    .frame(minHeight: 44)
                TextField(agentText("What it is for (optional)"), text: $about, axis: .vertical)
                    .lineLimit(3...8)
                TextField(agentText("Monthly spending limit in US dollars (optional)"), text: $limit)
                    .keyboardType(.decimalPad)
                    .frame(minHeight: 44)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: agentText("It uses this workspace's AI model. You can change more in Dewee on the web."))
                    if cents == nil, !limit.isEmpty {
                        Text(verbatim: agentText("Write the limit as a number from 0 to 1,000,000."))
                    }
                }
                .footerNote()
            }
            Section {
                Button {
                    let draft = AgentDraft(name: name, about: about, monthlyBudgetCents: cents)
                    Task { await store.submit(.create(draft)) }
                } label: {
                    Text(verbatim: agentText("Create agent")).frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(!canSend(store))
            }
        }
    }

    private var cents: Int? {
        let text = limit.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let value = try? Decimal(text, format: .number), value >= 0, value <= 1_000_000 else {
            return nil
        }
        return NSDecimalNumber(decimal: value * 100).intValue
    }

    private func canSend(_ store: AgentChangeStore) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch store.entry(.newAgent)?.stage {
        case .sending, .waiting, .unclear: return false
        default: break
        }
        return !trimmed.isEmpty && trimmed.count <= 100 && about.count <= 2000 && (limit.isEmpty || cents != nil)
    }
}
