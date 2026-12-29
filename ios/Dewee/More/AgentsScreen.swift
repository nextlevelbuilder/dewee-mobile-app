import DeweeCore
import DeweeFeatures
import SwiftUI

/// The agents the person may chat with. Choosing one starts a chat; owners and admins can also
/// create agents and manage what they may use.
struct AgentsScreen: View {
    let open: OpenWorkspace
    @Environment(ShellNavigator.self) private var navigator
    @Environment(AppModel.self) private var model

    var body: some View {
        let changes = open.store { AgentChangeStore($0) }
        LiveReadView(open: open, read: LiveRead<AgentList>.agents(in: open.context)) { list in
            creating(changes)
            AgentChangeRows(store: changes, target: .newAgent, open: open)
            Section {
                if list.agents.items.isEmpty {
                    EmptyNote(title: "No agents to chat with")
                }
                ForEach(list.agents.items) { agent in
                    HStack {
                        Button {
                            navigator.open(.agent(key: agent.key))
                        } label: {
                            AgentRow(agent: agent)
                        }
                        .accessibilityHint(Text("Starts a new chat"))
                        if changes.mayChange {
                            Button {
                                manage(agent)
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text(verbatim: agentText("Manage \(displayName(agent))")))
                        }
                    }
                    .buttonStyle(.borderless)
                }
            } footer: {
                if list.agents.unreadableCount > 0 {
                    Text("Some agents can't be shown in this version of the app.").footerNote()
                }
            }
        }
        .onChange(of: changes.doneCount) { Task { await model.shell?.refresh() } }
    }

    @ViewBuilder private func creating(_ changes: AgentChangeStore) -> some View {
        if changes.mayChange {
            Section {
                NavigationLink(value: ShellStep.more(.agent(.new))) {
                    Label { Text(verbatim: agentText("New agent")) } icon: { Image(systemName: "plus") }
                        .frame(minHeight: 44)
                }
            }
        } else if open.context.role.mayManageWorkspace,
                  open.context.capabilities.state(of: .agents) == .scopeRequired {
            Section {
                NoteRow(
                    title: agentText("Creating and managing agents needs another permission"),
                    message: model.asksAtSignIn(.agents)
                        ? agentText("Sign out and sign in again to allow this on your device.")
                        : agentText("Use Dewee on the web for this."),
                    systemImage: "key")
            }
        }
    }

    private func manage(_ agent: AgentSummary) {
        let path = navigator.path(in: navigator.selection)
        path.wrappedValue.append(.more(.agent(.manage(key: agent.key, name: displayName(agent)))))
    }

    private func displayName(_ agent: AgentSummary) -> String {
        let name = agent.name.plainLine
        return name.isEmpty ? String(localized: "Unnamed agent") : name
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
