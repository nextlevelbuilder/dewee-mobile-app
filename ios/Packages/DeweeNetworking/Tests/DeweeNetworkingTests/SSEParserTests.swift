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

    func testFixtureParsesIdenticallyForEveryChunkSize() throws {
        let text = String(decoding: try ConformanceFixtures.data("relay/chat-stream.sse"), as: UTF8.self)
        let whole = try parse(text)
        XCTAssertEqual(whole.count, 8)
        XCTAssertEqual(whole[1], SSEFrame(event: "message.delta", data: #"{"delta":"Xin chào"}"#))
        XCTAssertEqual(whole[4].data.components(separatedBy: "\n").count, 2, "multi-line data joins with LF")
        XCTAssertEqual(whole[5].id, "7")
        XCTAssertEqual(whole[6].id, "7", "last event id persists")
        for size in [1, 2, 3, 7, 64] {
            XCTAssertEqual(try parse(text, chunkSize: size), whole, "chunk size \(size)")
        }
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
}
