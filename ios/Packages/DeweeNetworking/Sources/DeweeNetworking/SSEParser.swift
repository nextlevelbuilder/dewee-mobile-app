import DeweeCore
import Foundation

/// Incremental Server-Sent Events parser (WHATWG HTML "event stream interpretation").
///
/// Works on raw bytes fed in arbitrary chunks: lines end in LF, CRLF or CR (a CR at the end of one
/// chunk followed by LF in the next is one line end), and a line is decoded as UTF-8 only once it is
/// complete, so a multi-byte character split across chunks survives. Empty lines are kept because
/// they dispatch events. A trailing event without its blank line is discarded at end of stream, as
/// the spec requires.
public struct SSEParser: Sendable {
    /// Upper bound for one line, so a hostile or broken stream cannot grow memory without limit.
    public static let maximumLineBytes = 1 << 20

    /// Upper bound for the data of one event, which may span any number of lines.
    public static let maximumEventBytes = 4 << 20

    public enum ParserError: Error, Equatable {
        case lineTooLong
        case eventTooLong
    }

    private var lineBuffer: [UInt8] = []
    private var lastWasCR = false
    private var isFirstLine = true
    private var eventType: String?
    private var dataBuffer = ""
    private var hasData = false
    private var lastEventID: String?

    public init() {}

    /// Consumes `bytes` and returns every event completed by them.
    public mutating func feed<Bytes: Sequence>(_ bytes: Bytes) throws -> [SSEFrame] where Bytes.Element == UInt8 {
        var frames: [SSEFrame] = []
        for byte in bytes {
            switch byte {
            case 0x0A where lastWasCR:
                lastWasCR = false // second half of CRLF, line already ended at CR
            case 0x0A, 0x0D:
                lastWasCR = byte == 0x0D
                if let frame = try endLine() { frames.append(frame) }
            default:
                lastWasCR = false
                guard lineBuffer.count < Self.maximumLineBytes else { throw ParserError.lineTooLong }
                lineBuffer.append(byte)
            }
        }
        return frames
    }

    private mutating func endLine() throws -> SSEFrame? {
        var bytes = lineBuffer[...]
        lineBuffer.removeAll(keepingCapacity: true)
        if isFirstLine {
            isFirstLine = false
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        }
        let line = String(decoding: bytes, as: UTF8.self)
        return try process(line)
    }

    private mutating func process(_ line: String) throws -> SSEFrame? {
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil }

        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = line[...]
            value = ""
        }

        switch field {
        case "event":
            eventType = String(value)
        case "data":
            guard dataBuffer.utf8.count + value.utf8.count < Self.maximumEventBytes else { throw ParserError.eventTooLong }
            dataBuffer += value
            dataBuffer += "\n"
            hasData = true
        case "id":
            if !value.contains("\u{0}") { lastEventID = String(value) }
        default:
            break // `retry` and unknown fields are ignored
        }
        return nil
    }

    private mutating func dispatch() -> SSEFrame? {
        defer {
            eventType = nil
            dataBuffer = ""
            hasData = false
        }
        guard hasData else { return nil }
        var data = dataBuffer
        if data.hasSuffix("\n") { data.removeLast() }
        let type = eventType.flatMap { $0.isEmpty ? nil : $0 }
        return SSEFrame(event: type, data: data, id: lastEventID)
    }
}
