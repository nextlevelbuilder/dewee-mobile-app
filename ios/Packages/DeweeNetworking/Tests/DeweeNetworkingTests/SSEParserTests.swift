import DeweeCore
import DeweeNetworking
import DeweeTestSupport
import XCTest

final class SSEParserTests: XCTestCase {
    private func parse(_ text: String, chunkSize: Int = .max) throws -> [SSEFrame] {
        var parser = SSEParser()
        let bytes = Array(text.utf8)
        var frames: [SSEFrame] = []
        var index = 0
        while index < bytes.count {
            let end = min(index + chunkSize, bytes.count)
            frames += try parser.feed(bytes[index..<end])
            index = end
        }
        return frames
    }

    func testFixturesParseIdenticallyForEveryChunkSize() throws {
        let fixtures = ["stream-text-ok", "stream-error-ok", "stream-stopped-ok", "stream-unknown-optional-field", "stream-reject-malformed-data"]
        for name in fixtures {
            let text = String(decoding: try ConformanceFixtures.data("fixtures/sse/\(name).sse"), as: UTF8.self)
            let whole = try parse(text)
            XCTAssertFalse(whole.isEmpty, name)
            // Size 1 splits every multi-byte Vietnamese character across chunks.
            for size in [1, 2, 3, 7, 64] {
                XCTAssertEqual(try parse(text, chunkSize: size), whole, "\(name) chunk size \(size)")
            }
        }
        let text = String(decoding: try ConformanceFixtures.data("fixtures/sse/stream-text-ok.sse"), as: UTF8.self)
        let frames = try parse(text, chunkSize: 1)
        XCTAssertEqual(frames.map(\.event), ["chat.started", "message.delta", "message.delta", "message.completed"])
        XCTAssertEqual(frames[2], SSEFrame(event: "message.delta", data: #"{"delta":"chào!"}"#))
    }

    func testMultiLineDataAndLastEventID() throws {
        let frames = try parse("id: 7\nevent: a\ndata: one\ndata: two\n\nevent: b\ndata: x\n\n")
        XCTAssertEqual(frames[0], SSEFrame(event: "a", data: "one\ntwo", id: "7"))
        XCTAssertEqual(frames[1].id, "7", "last event id persists")
    }

    func testLineEndingsCRLFAndCRAndCommentsAndBOM() throws {
        let text = "\u{FEFF}: comment\r\nevent: a\r\ndata: 1\r\n\r\nevent: b\rdata: 2\r\rdata:3\n\n"
        let expected = [SSEFrame(event: "a", data: "1"), SSEFrame(event: "b", data: "2"), SSEFrame(event: nil, data: "3")]
        XCTAssertEqual(try parse(text), expected)
        XCTAssertEqual(try parse(text, chunkSize: 1), expected)
    }

    func testCRAtChunkEndFollowedByLFIsOneLineEnd() throws {
        var parser = SSEParser()
        XCTAssertEqual(try parser.feed(Array("data: x\r".utf8)), [])
        XCTAssertEqual(try parser.feed(Array("\n\r".utf8)), [SSEFrame(event: nil, data: "x")])
    }

    func testEventWithoutDataIsNotDispatchedAndTypeResets() throws {
        XCTAssertEqual(try parse("event: ping\n\ndata: y\n\n"), [SSEFrame(event: nil, data: "y")])
    }

    func testUnterminatedEventIsDiscarded() throws {
        XCTAssertEqual(try parse("data: partial"), [])
    }

    func testFieldWithoutColonAndUnknownFieldsAreHandled() throws {
        XCTAssertEqual(try parse("data\nretry: 10\nfoo: bar\n\n"), [SSEFrame(event: nil, data: "")])
    }

    func testOversizedLineIsRejected() {
        var parser = SSEParser()
        let line = [UInt8](repeating: 0x61, count: SSEParser.maximumLineBytes + 1)
        XCTAssertThrowsError(try parser.feed(line)) { error in
            XCTAssertEqual(error as? SSEParser.ParserError, .lineTooLong)
        }
    }

    func testAnEventOfEndlessDataLinesIsRefused() {
        var parser = SSEParser()
        let line = Data("data: ".utf8) + Data(repeating: 0x61, count: 1 << 19) + Data("\n".utf8)
        XCTAssertThrowsError(try (0..<16).forEach { _ in _ = try parser.feed(line) }) { error in
            XCTAssertEqual(error as? SSEParser.ParserError, .eventTooLong)
        }
    }
}
