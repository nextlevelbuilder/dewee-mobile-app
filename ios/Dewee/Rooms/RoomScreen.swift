import DeweeCore
import DeweeFeatures
import SwiftUI

/// One room opened from the list.
struct RoomRouteScreen: View {
    let roomID: String

    var body: some View {
        WorkspaceGate(tab: .chats) { open in
            if open.context.hasRooms {
                RoomScreen(store: open.store { RoomsStore($0) }, roomID: roomID)
            } else {
                CapabilityUnavailableView(state: open.context.capabilities.state(of: .collab))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RoomScreen: View {
    let store: RoomsStore
    let roomID: String

    var body: some View {
        let room = store.conversation(roomID)
        RoomContent(store: store, room: room).id(ObjectIdentifier(room))
    }
}

private struct RoomContent: View {
    let store: RoomsStore
    let room: RoomConversation

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme
    @Environment(ShellNavigator.self) private var navigator
    @FocusState private var composerFocused: Bool
    @State private var showsMembers = false
    @State private var attempt = 0

    private struct RunKey: Hashable {
        let isActive: Bool
        let attempt: Int
    }

    var body: some View {
        content
            .background(theme.paper)
            .navigationTitle(title)
            .toolbar {
                if room.feed?.room.kind == .room {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showsMembers = true } label: {
                            Image(systemName: "person.2")
                        }
                        .accessibilityLabel(Text("Members", tableName: "Rooms"))
                    }
                }
            }
            .onAppear { room.enter() }
            .onDisappear { room.leave() }
            // Followed only while the room is on screen and the app is in front.
            .task(id: RunKey(isActive: scenePhase == .active, attempt: attempt)) {
                if scenePhase == .active { await room.run() }
            }
            .task(id: RunKey(isActive: scenePhase == .active, attempt: attempt)) {
                if scenePhase == .active { await keepPeopleCurrent() }
            }
            .sheet(isPresented: $showsMembers) { RoomMembersSheet(store: store, room: room) }
            .onChange(of: room.hasLeft) { _, left in
                guard left else { return }
                showsMembers = false
                navigator.path(in: .chats).wrappedValue = []
            }
            .onChange(of: room.phase) { _, phase in
                if case .failed = phase { showsMembers = false }
            }
    }

    /// Names come from the workspace's people, read again once a minute.
    private func keepPeopleCurrent() async {
        while !Task.isCancelled {
            await store.refresh()
            if case .failed = store.phase { return }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }

    private var title: String {
        guard let feed = room.feed else { return "" }
        return store.title(of: feed.room) ?? RoomCopy.fallbackTitle(feed.room.kind)
    }

    @ViewBuilder private var content: some View {
        if let feed = room.feed {
            VStack(spacing: 0) {
                notices(feed)
                RoomTimeline(
                    store: store, room: room, feed: feed, isCovered: showsMembers,
                    reply: { message in
                        room.reply(to: message)
                        composerFocused = true
                    })
                Divider()
                if room.mayPost {
                    RoomComposer(store: store, room: room, name: title, focus: $composerFocused)
                } else {
                    Text("You can read this conversation. Sending is unavailable.", tableName: "Rooms")
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                }
            }
        } else if case .failed(let failure) = room.phase {
            LoadFailureView(failure: failure) {
                room.reload()
                attempt += 1
            }
        } else {
            ProgressView { Text("Loading messages…", tableName: "Rooms") }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func notices(_ feed: RoomFeed) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let failure = room.staleFailure {
                StaleNotice(failure: failure) {
                    room.reload()
                    attempt += 1
                }
            }
            if feed.room.kind == .room {
                Text("People: \(feed.members.count) · Agents: \(feed.agents.count)", tableName: "Rooms")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            if room.isPartiallyInvited {
                dismissible(Text("The group was created, but some invitations weren't confirmed. Check the members before adding anyone.", tableName: "Rooms")) {
                    room.isPartiallyInvited = false
                }
            }
            if room.changeFailed {
                dismissible(Text("The change wasn't confirmed. Check the members and your access before trying again.", tableName: "Rooms")) {
                    room.dismissChangeFailure()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private func dismissible(_ text: Text, _ dismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(theme.warning)
                .accessibilityHidden(true)
            text
                .font(.footnote)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Dismiss", tableName: "Rooms"))
        }
    }
}
