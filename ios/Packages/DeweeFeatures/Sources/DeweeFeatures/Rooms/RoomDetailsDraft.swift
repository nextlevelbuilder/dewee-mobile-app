import DeweeCore

/// A group's name, topic and visibility while they are edited.
public struct RoomDetailsDraft: Equatable, Sendable {
    /// The room as the fields were last filled from it.
    public private(set) var base: Room
    public var name: String
    public var topic: String
    public var visibility: RoomListing

    public init(_ room: Room) {
        base = room
        name = room.name
        topic = room.topic
        visibility = room.visibility
    }

    /// The room changed elsewhere: what the person has not edited follows it, so it is not
    /// overwritten; what they typed stays.
    public mutating func rebase(on room: Room) {
        if name == base.name { name = room.name }
        if topic == base.topic { topic = room.topic }
        if visibility == base.visibility { visibility = room.visibility }
        base = room
    }
}
