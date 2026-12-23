import DeweeCore
import DeweeFeatures
import SwiftUI

/// The agents the person may chat with. Choosing one starts a chat.
struct AgentsScreen: View {
    let open: OpenWorkspace
    @Environment(ShellNavigator.self) private var navigator

    var body: some View {
        LiveReadView(open: open, read: LiveRead<AgentList>.agents(in: open.context)) { list in
            Section {
                if list.agents.items.isEmpty {
                    EmptyNote(title: "No agents to chat with")
                }
                ForEach(list.agents.items) { agent in
                    Button {
                        navigator.open(.agent(key: agent.key))
                    } label: {
                        AgentRow(agent: agent)
                    }
                    .accessibilityHint(Text("Starts a new chat"))
                }
            } footer: {
                if list.agents.unreadableCount > 0 {
                    Text("Some agents can't be shown in this version of the app.").footerNote()
                }
            }
        }
    }
}

private struct AgentRow: View {
    let agent: AgentSummary
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            if agent.isSuper {
                Text("Super Agent")
                    .font(.footnote)
                    .foregroundStyle(theme.accent)
            }
            if !agent.model.isEmpty {
                Text("AI model: \(agent.model.plainLine)")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        let name = agent.name.plainLine
        return name.isEmpty ? String(localized: "Unnamed agent") : name
    }
}
