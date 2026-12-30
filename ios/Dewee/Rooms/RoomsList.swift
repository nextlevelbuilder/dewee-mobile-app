import DeweeCore
import DeweeFeatures
import SwiftUI

/// The person's group and direct messages. Read again while it is on screen.
struct RoomsList: View {
    let store: RoomsStore

    @Environment(ShellNavigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase
    @State private var creating: NewConversationKind?
    @State private var attempt = 0

    private struct PollKey: Hashable {
        let store: ObjectIdentifier
        let isActive: Bool
        let attempt: Int
    }

    var body: some View {
        content
            .task(id: PollKey(store: ObjectIdentifier(store), isActive: scenePhase == .active, attempt: attempt)) {
                if scenePhase == .active { await poll() }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) { newMenu }
            }
            .sheet(item: $creating) { kind in
                NewConversationSheet(store: store, kind: kind) { roomID, isPartial in
                    if isPartial { store.conversation(roomID).isPartiallyInvited = true }
                    navigator.choose(.room(id: roomID))
                }
            }
    }

    /// The people are read once a minute, the list every quarter of one.
    private func poll() async {
        var round = 0
        while !Task.isCancelled {
            if round % 4 == 0 { await store.refresh() } else { await store.refreshList() }
            // Access ended or nothing could be read: asking again is the person's choice.
            if case .failed = store.phase { return }
            round += 1
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
    }

    private var newMenu: some View {
        Menu {
            Button { creating = .group } label: {
                Label { Text("New group", tableName: "Rooms") } icon: { Image(systemName: "person.3") }
            }
            Button { creating = .direct } label: {
                Label { Text("Message a person", tableName: "Rooms") } icon: { Image(systemName: "person") }
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .accessibilityLabel(Text("New conversation", tableName: "Rooms"))
        }
        .disabled(store.phase != .loaded)
    }

    @ViewBuilder private var content: some View {
        switch store.phase {
        case .loading:
            ProgressView { Text("Loading conversations…", tableName: "Rooms") }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let failure):
            LoadFailureView(failure: failure) { attempt += 1 }
        case .loaded:
            if store.rooms.isEmpty && !store.hasMore && store.staleFailure == nil && !store.hasUnreadable {
                StateView(
                    systemImage: "person.3", title: "No conversations yet",
                    message: "Start a group or message a person in this workspace.",
                    actionTitle: "New group", action: { creating = .group }, table: "Rooms")
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScreenList {
            if let failure = store.staleFailure {
                Section { StaleNotice(failure: failure) { Task { await store.refresh() } } }
            }
            Section {
                ForEach(store.rooms) { room in
                    StepLink(step: .room(id: room.id)) {
                        RoomRow(room: room, title: store.title(of: room))
                    }
                }
                if store.hasMore {
                    ShowMoreButton(isLoading: store.isLoadingMore) { Task { await store.loadMore() } }
                }
            } footer: {
                if store.hasUnreadable {
                    Text("Some conversations can't be shown in this version of the app.", tableName: "Rooms")
                        .footerNote()
                }
            }
        }
        .refreshable { await store.refresh() }
    }
}

private struct RoomRow: View {
    let room: Room
    let title: String?
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title ?? RoomCopy.fallbackTitle(room.kind))
                    .font(.body.weight(room.unread > 0 ? .semibold : .regular))
                    .foregroundStyle(theme.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? 6 : 2)
                if room.unread > 0 {
                    Text("New messages: \(room.unread)", tableName: "Rooms")
                        .font(.footnote)
                        .foregroundStyle(theme.accent)
                } else if room.status != .active {
                    Text("Read only", tableName: "Rooms")
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
        } icon: {
            Image(systemName: room.kind == .dm ? "person" : "person.3")
                .accessibilityLabel(room.kind == .dm ? Text("Direct message", tableName: "Rooms") : Text("Group", tableName: "Rooms"))
        }
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
