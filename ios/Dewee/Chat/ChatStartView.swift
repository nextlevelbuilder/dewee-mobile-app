import DeweeCore
import DeweeFeatures
import SwiftUI

/// A chat without messages: whom it goes to, and a few ways to begin.
struct ChatStartView: View {
    let store: ChatStore
    let conversation: ChatConversation
    let agentName: String?
    let choose: (String?) -> Void
    let picked: () -> Void

    @State private var choosesAgent = false
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(theme.inkSecondary)
                    .accessibilityHidden(true)
                title
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Describe what you need in your own words. Replies appear here, and you can stop one at any time.")
                    .foregroundStyle(theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if conversation.isUnstartedNewChat { agentRow }
                starters
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $choosesAgent) {
            if case .loaded(let choices) = store.agents {
                AgentPicker(choices: choices, current: conversation.newChatAgentKey, choose: choose)
            }
        }
    }

    private var title: Text {
        if let agentName { Text("Ask \(agentName)") } else { Text("Ask your Super Agent") }
    }

    @ViewBuilder private var agentRow: some View {
        switch store.agents {
        case .loading:
            EmptyView()
        case .failed:
            VStack(spacing: 4) {
                Text("Your other agents couldn't load.")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
                Button { Task { await store.loadAgents() } } label: {
                    Text("Try again").frame(minHeight: theme.minimumTouchTarget)
                }
            }
        case .loaded(let choices):
            if choices.count > 1 {
                Button { choosesAgent = true } label: {
                    Label("Choose another agent", systemImage: "person.2")
                        .frame(minHeight: theme.minimumTouchTarget)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var starters: some View {
        VStack(spacing: 8) {
            ForEach(conversation.suggestions) { suggestion in
                Button {
                    conversation.stage(suggestion.message)
                    picked()
                } label: {
                    Text(suggestion.title)
                        .foregroundStyle(theme.ink)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Puts this into your message"))
            }
        }
    }
}

/// The agents this person may start a chat with.
private struct AgentPicker: View {
    let choices: [ChatAgentChoice]
    let current: String?
    let choose: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScreenList {
                Section {
                    ForEach(choices) { choice in row(choice) }
                } footer: {
                    Text("An agent stays with its chat. To talk to another one later, start a new chat.")
                }
            }
            .navigationTitle("Choose an agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
    }

    private func row(_ choice: ChatAgentChoice) -> some View {
        let isCurrent = choice.agentKey == current
        return Button {
            dismiss()
            choose(choice.agentKey)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: choice.name).foregroundStyle(theme.ink)
                    if choice.isSuper {
                        Text("Main agent").font(.footnote).foregroundStyle(theme.inkSecondary)
                    }
                }
                Spacer()
                if isCurrent { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(minHeight: theme.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
