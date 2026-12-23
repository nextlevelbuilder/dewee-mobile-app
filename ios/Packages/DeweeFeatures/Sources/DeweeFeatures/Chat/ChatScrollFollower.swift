import Foundation
import Observation

/// Decides whether the message list keeps showing the newest text while it grows. It follows until
/// the person scrolls up, and again once they are back at the end, so reading is never interrupted.
@MainActor
@Observable
public final class ChatScrollFollower {
    public private(set) var isFollowing = true
    @ObservationIgnored private var anchor: CGFloat?
    @ObservationIgnored private var last: (top: CGFloat, length: CGFloat, height: CGFloat)?
    @ObservationIgnored private var settled: ContinuousClock.Instant?

    /// Distances under this are still "at the end".
    static let tolerance: CGFloat = 40
    /// How long the list may still correct its own position after its content changed.
    static let settling: Duration = .milliseconds(500)

    public init() {}

    /// - Parameters:
    ///   - top, bottom: the edges of the whole content, measured from the top of the visible area.
    ///   - height: the height of the visible area.
    ///   - byPerson: whether a person may be moving the content right now.
    /// - Returns: true when the list itself left the end out of sight, so it has to be shown again.
    @discardableResult
    public func measured(
        top: CGFloat, bottom: CGFloat, height: CGFloat, byPerson: Bool = true, at now: ContinuousClock.Instant = .now
    ) -> Bool {
        let before = last
        last = (top, bottom - top, height)
        let isNewLayout = before.map { abs($0.length - (bottom - top)) > 0.5 || $0.height != height } ?? false
        if isNewLayout { settled = now + Self.settling }
        let isOwnMove = isNewLayout || (!byPerson && settled.map { now < $0 } ?? false)
        if bottom - height <= Self.tolerance {
            // Where the top edge is at the exact end, so a slow scroll away from it still adds up.
            anchor = top - max(0, bottom - height)
            set(following: true)
        } else if isFollowing {
            // A list that measures its rows as they appear moves both edges when its length changes, and may
            // correct its position a moment later. Any other move down is a person's.
            if isOwnMove, let before, let anchor, top > before.top { self.anchor = anchor + top - before.top }
            let highest = min(anchor ?? top, top)
            anchor = highest
            if top - highest > Self.tolerance { set(following: false) }
        }
        return isOwnMove && isFollowing && bottom - height > Self.tolerance
    }

    /// The person asked for the end, or sent a message.
    public func follow(at now: ContinuousClock.Instant = .now) {
        anchor = nil
        settled = now + Self.settling
        set(following: true)
    }

    private func set(following: Bool) {
        if isFollowing != following { isFollowing = following }
    }
}
