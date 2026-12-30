import DeweeCore
import DeweeFeatures
import SwiftUI

/// Who is in a group, and what this person may change about it. Every removal is confirmed by name.
struct RoomMembersSheet: View {
    let store: RoomsStore
    let room: RoomConversation

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var asksToConfirm = false
    @State private var removal: Removal?
    @State private var editing: EditedRoom?

    private enum Removal {
        case person(RoomMember, name: String)
        case agent(RoomAgent, name: String)
        case myself
    }

    var body: some View {
        NavigationStack {
            content
                // Outside the list, so what is typed survives the room being read again.
                .sheet(item: $editing) { editing in
                    GroupDetailsScreen(room: room, saved: editing.room)
                }
                .navigationTitle(Text("Members", tableName: "Rooms"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Text("Done", tableName: "Rooms") }
                    }
                }
                .confirmationDialog(
                    Text(verbatim: confirmationTitle), isPresented: $asksToConfirm, titleVisibility: .visible,
                    presenting: removal
                ) { removal in
                    Button(role: .destructive) { confirm(removal) } label: {
                        Text(verbatim: confirmationAction(removal))
                    }
                    Button(role: .cancel) {} label: { Text("Cancel", tableName: "Rooms") }
                } message: { removal in
                    Text(verbatim: consequence(removal))
                }
        }
    }

    @ViewBuilder private var content: some View {
        if let feed = room.feed {
            list(feed)
        } else {
            ProgressView { Text("Saving…", tableName: "Rooms") }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(_ feed: RoomFeed) -> some View {
        ScreenList {
            if room.changeWasStale {
                Section {
                    Text("The group changed. Check it, then try again.", tableName: "Rooms")
                        .foregroundStyle(theme.ink)
                }
            }
            if room.changeFailed {
                Section {
                    Text("The change wasn't confirmed. Check the members and your access before trying again.", tableName: "Rooms")
                        .foregroundStyle(theme.ink)
                }
            }
            Section {
                ForEach(feed.members) { member in personRow(member) }
                ForEach(feed.agents) { agent in agentRow(agent) }
            }
            if room.mayManage {
                Section {
                    NavigationLink {
                        AddMembersScreen(store: store, room: room)
                    } label: {
                        Label { Text("Add people or agents", tableName: "Rooms") } icon: { Image(systemName: "person.badge.plus") }
                    }
                    .frame(minHeight: theme.minimumTouchTarget)
                    if room.mayEditDetails {
                        Button { editing = EditedRoom(room: feed.room) } label: {
                            Label { Text("Name, topic and visibility", tableName: "Rooms") } icon: { Image(systemName: "pencil") }
                        }
                        .frame(minHeight: theme.minimumTouchTarget)
                    }
                    if room.mayChangeDefaults {
                        NavigationLink {
                            HistoryDefaultsScreen(room: room, saved: feed.room)
                        } label: {
                            Label { Text("History for people who join", tableName: "Rooms") } icon: { Image(systemName: "clock") }
                        }
                        .frame(minHeight: theme.minimumTouchTarget)
                    }
                } footer: {
                    if !room.mayAddAgents {
                        Text("Agents can't be added in this workspace.", tableName: "Rooms").footerNote()
                    }
                }
            }
            if room.mayLeave {
                Section {
                    Button(role: .destructive) { ask(.myself) } label: {
                        Label { Text("Leave group", tableName: "Rooms") } icon: { Image(systemName: "rectangle.portrait.and.arrow.right") }
                    }
                    .frame(minHeight: theme.minimumTouchTarget)
                }
            }
        }
        .disabled(room.isChanging)
        .overlay { if room.isChanging { ProgressView() } }
    }

    private func personRow(_ member: RoomMember) -> some View {
        let name = RoomCopy.personName(member.userID, store)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(theme.ink)
                Text(verbatim: RoomCopy.role(member.role))
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if room.mayRemove(member) || room.mayChangeHistory(of: member) {
                Menu {
                    if room.mayChangeHistory(of: member) {
                        Menu {
                            ForEach(RoomHistory.choices, id: \.self) { history in
                                Button {
                                    Task { await room.setHistory(history, for: member) }
                                } label: {
                                    Text(verbatim: RoomCopy.history(history))
                                }
                            }
                        } label: {
                            Text("Change earlier messages they can read", tableName: "Rooms")
                        }
                    }
                    if room.mayRemove(member) {
                        Button(role: .destructive) { ask(.person(member, name: name)) } label: {
                            Text("Remove \(name)", tableName: "Rooms")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Options for \(name)", tableName: "Rooms"))
            }
        }
    }

    private func agentRow(_ agent: RoomAgent) -> some View {
        let name = RoomCopy.agentName(agent)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(theme.ink)
                Text("Agent", tableName: "Rooms")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if room.mayManage {
                Button { ask(.agent(agent, name: name)) } label: {
                    Image(systemName: "minus.circle")
                        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Remove \(name)", tableName: "Rooms"))
            }
        }
    }

    private func ask(_ removal: Removal) {
        self.removal = removal
        asksToConfirm = true
    }

    private var groupName: String {
        guard let feed = room.feed else { return "" }
        return store.title(of: feed.room) ?? RoomCopy.fallbackTitle(feed.room.kind)
    }

    private var confirmationTitle: String {
        switch removal {
        case .person(_, let name), .agent(_, let name): String(localized: "Remove \(name)?", table: "Rooms")
        case .myself: String(localized: "Leave \(groupName)?", table: "Rooms")
        case nil: ""
        }
    }

    private func confirmationAction(_ removal: Removal) -> String {
        switch removal {
        case .person(_, let name), .agent(_, let name): String(localized: "Remove \(name)", table: "Rooms")
        case .myself: String(localized: "Leave group", table: "Rooms")
        }
    }

    private func consequence(_ removal: Removal) -> String {
        switch removal {
        case .person(_, let name): String(localized: "\(name) will lose access to this group.", table: "Rooms")
        case .agent(_, let name): String(localized: "\(name) can no longer be asked in this group.", table: "Rooms")
        case .myself: String(localized: "You'll lose access until someone adds you again.", table: "Rooms")
        }
    }

    private func confirm(_ removal: Removal) {
        Task {
            switch removal {
            case .person(let member, _): await room.remove(member)
            case .agent(let agent, _): await room.remove(agent)
            case .myself: await room.leaveRoom()
            }
        }
    }
}

private struct AddMembersScreen: View {
    let store: RoomsStore
    let room: RoomConversation

    @Environment(\.dismiss) private var dismiss
    @State private var people: Set<String> = []
    @State private var agents: Set<String> = []
    @State private var role: RoomRole = .member
    @State private var query = ""

    private var candidates: [RoomPerson] {
        let inside = Set(room.feed?.members.map(\.userID) ?? [])
        let all = store.directory?.users.items.filter {
            $0.userID != store.directory?.selfUserID && !inside.contains($0.userID)
        } ?? []
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? all : all.filter { $0.name.localizedStandardContains(text) }
    }

    var body: some View {
        ScreenList {
            Section {
                if candidates.isEmpty {
                    EmptyNote(title: "No people found", table: "Rooms")
                }
                ForEach(candidates) { person in
                    PickRow(name: person.name.plainLine, isChosen: people.contains(person.userID)) {
                        if people.remove(person.userID) == nil { people.insert(person.userID) }
                    }
                }
            } header: {
                Text("People", tableName: "Rooms")
            } footer: {
                if store.directory?.truncated == true {
                    Text("Only the first part of the workspace's people is listed.", tableName: "Rooms").footerNote()
                }
            }
            if !people.isEmpty {
                Section {
                    Picker(selection: $role) {
                        ForEach(room.assignableRoles, id: \.self) { role in
                            Text(verbatim: RoomCopy.role(role)).tag(role)
                        }
                    } label: {
                        Text("Role", tableName: "Rooms")
                    }
                }
            }
            if room.mayAddAgents {
                RoomAgentPicker(
                    context: store.context, excluded: Set(room.feed?.agents.map(\.key) ?? []), chosen: $agents)
            }
        }
        .searchable(text: $query, prompt: Text("Search by name", tableName: "Rooms"))
        .navigationTitle(Text("Add people or agents", tableName: "Rooms"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    let chosenPeople = people.sorted()
                    let chosenAgents = agents.sorted()
                    let chosenRole = role
                    Task { await room.add(people: chosenPeople, agents: chosenAgents, role: chosenRole) }
                    dismiss()
                } label: {
                    Text("Add", tableName: "Rooms")
                }
                .disabled(people.isEmpty && agents.isEmpty)
            }
        }
    }
}

private struct EditedRoom: Identifiable {
    let room: Room
    var id: String { room.id }
}

private struct GroupDetailsScreen: View {
    let room: RoomConversation

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var draft: RoomDetailsDraft

    init(room: RoomConversation, saved: Room) {
        self.room = room
        _draft = State(initialValue: RoomDetailsDraft(saved))
    }

    var body: some View {
        NavigationStack { form }
            .interactiveDismissDisabled(room.isChanging)
            .onChange(of: room.feed?.room.version) { _, _ in
                if let latest = room.feed?.room { draft.rebase(on: latest) }
            }
    }

    private var form: some View {
        ScreenList {
            if room.changeWasStale {
                Section {
                    Text("The group changed. Check it, then try again.", tableName: "Rooms")
                        .foregroundStyle(theme.ink)
                }
            }
            if room.changeFailed {
                Section {
                    Text("The change wasn't confirmed. Check the members and your access before trying again.", tableName: "Rooms")
                        .foregroundStyle(theme.ink)
                }
            }
            Section {
                TextField(text: $draft.name) { Text("Group name", tableName: "Rooms") }
            } header: {
                Text("Group name", tableName: "Rooms")
            }
            Section {
                TextField(text: $draft.topic, axis: .vertical) { Text("Topic", tableName: "Rooms") }
                    .lineLimit(2...8)
            } header: {
                Text("Topic", tableName: "Rooms")
            }
            if draft.visibility != .unknown {
                Section {
                    Picker(selection: $draft.visibility) {
                        ForEach(RoomListing.choices, id: \.self) { choice in
                            Text(verbatim: RoomCopy.listing(choice)).tag(choice)
                        }
                    } label: {
                        Text("Visibility", tableName: "Rooms")
                    }
                } footer: {
                    Text("Only members can read or write here, whichever you choose.", tableName: "Rooms")
                        .footerNote()
                }
            }
        }
        .disabled(room.isChanging)
        .overlay { if room.isChanging { ProgressView() } }
        .navigationTitle(Text("Name, topic and visibility", tableName: "Rooms"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Text("Cancel", tableName: "Rooms") }
                    .disabled(room.isChanging)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    let edited = draft
                    Task {
                        if await room.updateDetails(
                            from: edited.base, name: edited.name, topic: edited.topic, visibility: edited.visibility) {
                            dismiss()
                        }
                    }
                } label: {
                    Text("Save", tableName: "Rooms")
                }
                .disabled(room.isChanging || !RoomConversation.mayUpdate(
                    draft.base, name: draft.name, topic: draft.topic, visibility: draft.visibility))
            }
        }
        .onAppear { room.dismissChangeFailure() }
    }
}

private struct HistoryDefaultsScreen: View {
    let room: RoomConversation
    /// The room as it was when choosing began.
    let saved: Room

    @Environment(\.dismiss) private var dismiss
    @State private var newMembers: RoomHistory
    @State private var returningMembers: RoomHistory
    @State private var version: Int

    init(room: RoomConversation, saved: Room) {
        self.room = room
        self.saved = saved
        _newMembers = State(initialValue: saved.newMemberHistory)
        _returningMembers = State(initialValue: saved.returningMemberHistory)
        _version = State(initialValue: saved.version)
    }

    var body: some View {
        ScreenList {
            Section {
                picker(Text("New members", tableName: "Rooms"), $newMembers)
                picker(Text("Returning members", tableName: "Rooms"), $returningMembers)
            } footer: {
                Text("How much of the earlier conversation people can read when they join.", tableName: "Rooms")
                    .footerNote()
            }
        }
        .navigationTitle(Text("History for people who join", tableName: "Rooms"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    let first = newMembers
                    let again = returningMembers
                    let base = version
                    Task { await room.setDefaults(newMembers: first, returningMembers: again, version: base) }
                    dismiss()
                } label: {
                    Text("Save", tableName: "Rooms")
                }
                .disabled(newMembers == saved.newMemberHistory && returningMembers == saved.returningMemberHistory)
            }
        }
    }

    private func picker(_ title: Text, _ selection: Binding<RoomHistory>) -> some View {
        Picker(selection: selection) {
            ForEach(RoomHistory.choices, id: \.self) { history in
                Text(verbatim: RoomCopy.history(history)).tag(history)
            }
        } label: {
            title
        }
    }
}
