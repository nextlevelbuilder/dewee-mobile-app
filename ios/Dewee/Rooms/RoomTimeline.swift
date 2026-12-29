import DeweeCore
import DeweeFeatures
import SwiftUI

/// The messages of a room, followed while new ones arrive until the person scrolls up to read.
struct RoomTimeline: View {
    let store: RoomsStore
    let room: RoomConversation
    let feed: RoomFeed
    /// Something is over the messages, so they do not count as read.
    let isCovered: Bool
    let reply: (RoomMessage) -> Void

    @State private var follower = ChatScrollFollower()
    @State private var touch = ScrollTouch()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let space = "room messages"
    private static let end = "end of the room"

    var body: some View {
        GeometryReader { visible in
            ScrollViewReader { proxy in
                ScrollView {
                    list
                        .background { position(in: visible.size.height, proxy) }
                        .background { ScrollTouchReader(touch: touch).accessibilityHidden(true) }
                }
                .coordinateSpace(.named(Self.space))
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    showEnd(proxy)
                    markSeen()
                }
                .onChange(of: feed.messages.last?.id) {
                    keepEnd(proxy)
                }
                .onChange(of: feed.messages.first?.id) { old, _ in
                    // Earlier messages were put above: stay at the one that was first.
                    if let old, !follower.isFollowing { proxy.scrollTo(old, anchor: .top) }
                }
                .onChange(of: visible.size.height) { keepEnd(proxy) }
                .onChange(of: feed.latestPublicSeq) { markSeen() }
                .onChange(of: follower.isFollowing) { markSeen() }
                .onChange(of: isCovered) { markSeen() }
                .onChange(of: scenePhase) { markSeen() }
                .overlay(alignment: .bottom) {
                    if !follower.isFollowing { jumpButton(proxy) }
                }
            }
        }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            if feed.hasOlder {
                ShowMoreButton(isLoading: room.isLoadingOlder) { room.loadOlder() }
                    .frame(maxWidth: .infinity)
            }
            if feed.messages.isEmpty {
                EmptyNote(title: "Start the conversation", table: "Rooms")
            }
            ForEach(feed.messages) { message in
                RoomMessageRow(store: store, room: room, feed: feed, message: message, reply: { reply(message) })
                    .id(message.id)
            }
            if feed.hasUnreadable {
                Text("Some messages can't be shown in this version of the app.", tableName: "Rooms")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
            Color.clear.frame(height: 1).id(Self.end)
        }
        .padding(16)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    private func markSeen() {
        if follower.isFollowing && !isCovered && scenePhase == .active { room.markSeen() }
    }

    private func position(in height: CGFloat, _ proxy: ScrollViewProxy) -> some View {
        GeometryReader { content in
            let frame = content.frame(in: .named(Self.space))
            Color.clear.onChange(of: frame, initial: true) { _, new in
                if follower.measured(
                    top: new.minY, bottom: new.maxY, height: height, byPerson: touch.mayBePerson) {
                    Task { keepEnd(proxy) }
                }
            }
        }
    }

    private func keepEnd(_ proxy: ScrollViewProxy) {
        guard follower.isFollowing else { return }
        touch.whenLetGo { if follower.isFollowing { showEnd(proxy) } }
    }

    private func showEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.end, anchor: .bottom)
    }

    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            follower.follow()
            withAnimation(reduceMotion ? nil : .default) { showEnd(proxy) }
        } label: {
            Label { Text("Jump to latest", tableName: "Rooms") } icon: { Image(systemName: "arrow.down") }
                .font(.callout)
                .padding(.horizontal, 16)
                .frame(minHeight: theme.minimumTouchTarget)
                .background(theme.surface, in: Capsule())
                .overlay { Capsule().stroke(theme.inkSecondary, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .padding(.bottom, 8)
    }
}
