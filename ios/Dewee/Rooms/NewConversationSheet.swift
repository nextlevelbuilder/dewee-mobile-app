import DeweeCore
import DeweeFeatures
import SwiftUI

enum NewConversationKind: String, Identifiable {
    case group, direct
    var id: Self { self }
}

/// A new private group, or a direct message to one person. People and agents are chosen by name.
struct NewConversationSheet: View {
    let store: RoomsStore
    let kind: NewConversationKind
    let opened: (_ roomID: String, _ isPartial: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var name = ""
    @State private var query = ""
    @State private var people: Set<String> = []
    @State private var agents: Set<String> = []
    @State private var failure: LoadFailure?
    @State private var isUnknown = false

    var body: some View {
        NavigationStack {
            ScreenList {
                if isUnknown {
                    Section {
                        note(Text("The result isn't confirmed. Check your conversations before trying again.", tableName: "Rooms"))
                    }
                }
                if let failure {
                    Section {
                        note(Text("It couldn't be created. Check your access and try again.", tableName: "Rooms"))
                        if let requestID = failure.requestID { TechnicalDetails(requestID: requestID) }
                    }
                }
                if kind == .group { nameSection }
                peopleSection
                if kind == .group && store.context.hasRoomAgents {
                    RoomAgentPicker(context: store.context, excluded: [], chosen: $agents)
                }
            }
            .searchable(text: $query, prompt: Text("Search by name", tableName: "Rooms"))
            .navigationTitle(kind == .group
                ? Text("New group", tableName: "Rooms") : Text("Message a person", tableName: "Rooms"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Cancel", tableName: "Rooms") }
                        .disabled(store.isCreating)
                }
                if kind == .group {
                    ToolbarItem(placement: .confirmationAction) {
                        if store.isCreating {
                            ProgressView()
                        } else {
                            Button { createGroup() } label: { Text("Create", tableName: "Rooms") }
                                .disabled(isUnknown || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || name.unicodeScalars.count > 160)
                        }
                    }
                }
            }
            .interactiveDismissDisabled(store.isCreating)
        }
    }

    private var nameSection: some View {
        Section {
            TextField(String(localized: "Group name", table: "Rooms"), text: $name)
                .frame(minHeight: theme.minimumTouchTarget)
        } footer: {
            Text("Only people and agents you add can join.", tableName: "Rooms").footerNote()
        }
    }

    private var others: [RoomPerson] {
        let all = store.directory?.users.items.filter { $0.userID != store.directory?.selfUserID } ?? []
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? all : all.filter { $0.name.localizedStandardContains(text) }
    }

    private var peopleSection: some View {
        Section {
            if others.isEmpty {
                EmptyNote(title: "No people found", table: "Rooms")
            }
            ForEach(others) { person in
                PickRow(name: person.name.plainLine, isChosen: people.contains(person.userID)) {
                    choose(person.userID)
                }
                .disabled(store.isCreating || isUnknown)
            }
        } header: {
            Text("People", tableName: "Rooms")
        } footer: {
            if store.directory?.truncated == true {
                Text("Only the first part of the workspace's people is listed.", tableName: "Rooms").footerNote()
            }
        }
    }

    private func note(_ text: Text) -> some View {
        Label {
            text.foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle").foregroundStyle(theme.warning)
        }
    }

    private func choose(_ userID: String) {
        if kind == .direct {
            finish { await store.openDirectMessage(with: userID) }
        } else if people.remove(userID) == nil {
            people.insert(userID)
        }
    }

    private func createGroup() {
        let name = name
        let people = people.sorted()
        let agents = agents.sorted()
        finish { await store.createGroup(name: name, people: people, agents: agents) }
    }

    private func finish(_ work: @escaping @MainActor () async -> RoomsStore.Creation?) {
        failure = nil
        Task {
            switch await work() {
            case .opened(let roomID, let isPartial):
                dismiss()
                opened(roomID, isPartial)
            case .failed(let failure):
                self.failure = failure
            case .unknown:
                isUnknown = true
            case nil:
                break
            }
        }
    }
}

/// The agents the person can add, by name.
struct RoomAgentPicker: View {
    let context: WorkspaceContext
    /// Keys already in the group.
    let excluded: Set<String>
    @Binding var chosen: Set<String>
    @State private var read: LiveRead<AgentList>

    init(context: WorkspaceContext, excluded: Set<String>, chosen: Binding<Set<String>>) {
        self.context = context
        self.excluded = excluded
        _chosen = chosen
        _read = State(initialValue: LiveRead<AgentList>.agents(in: context))
    }

    var body: some View {
        Section {
            if let list = read.value {
                let agents = list.agents.items.filter { !excluded.contains($0.key) }
                if agents.isEmpty {
                    EmptyNote(title: "No other agents to add", table: "Rooms")
                }
                ForEach(agents) { agent in
                    let name = agent.name.plainLine
                    PickRow(
                        name: name.isEmpty ? String(localized: "Agent", table: "Rooms") : name,
                        isChosen: chosen.contains(agent.key)
                    ) {
                        if chosen.remove(agent.key) == nil { chosen.insert(agent.key) }
                    }
                }
            } else if read.failure != nil {
                Button { Task { await read.refresh() } } label: {
                    Text("Agents couldn't load. Try again.", tableName: "Rooms")
                }
            } else {
                ProgressView()
            }
        } header: {
            Text("Agents", tableName: "Rooms")
        }
        .task { await read.refresh() }
    }
}
