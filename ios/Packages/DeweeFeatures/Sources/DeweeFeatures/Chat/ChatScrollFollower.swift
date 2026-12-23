import Foundation
import Observation

/// Decides whether the message list keeps showing the newest text while it grows. It follows until
/// the person scrolls up, and again once they are back at the end, so reading is never interrupted.
@MainActor
@Observable
public final class ChatScrollFollower {
    public private(set) var isFollowing = true
    @ObservationIgnored private var anchor: CGFloat?

    /// Distances under this are still "at the end".
    static let tolerance: CGFloat = 40

    public init() {}

    /// - Parameters:
    ///   - top, bottom: the edges of the whole content, measured from the top of the visible area.
    ///   - height: the height of the visible area.
    public func measured(top: CGFloat, bottom: CGFloat, height: CGFloat) {
        if bottom - height <= Self.tolerance {
            // Where the top edge is at the exact end, so a slow scroll away from it still adds up.
            anchor = top - max(0, bottom - height)
            set(following: true)
        } else if isFollowing {
            // Growing text moves only the bottom edge. Only a person moves the content down.
            let highest = min(anchor ?? top, top)
            anchor = highest
            if top - highest > Self.tolerance { set(following: false) }
        }
    }

    /// The person asked for the end, or sent a message.
    public func follow() {
        anchor = nil
        set(following: true)
    }

    private func set(following: Bool) {
        if isFollowing != following { isFollowing = following }
    }
}
