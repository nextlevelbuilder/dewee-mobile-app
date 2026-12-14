import DeweeCore
import DeweeTestSupport
import XCTest

final class DesignTokensTests: XCTestCase {
    func testSharedTokenFileLoadsBothThemes() throws {
        let tokens = try DesignTokens(data: ConformanceFixtures.designTokens())
        XCTAssertEqual(tokens.light["paper"], TokenColor(cssValue: "#FAFAFE"))
        XCTAssertNotNil(tokens.dark["ink"])
        XCTAssertNotNil(tokens.light["overlay"])
        XCTAssertEqual(tokens.minimumTouchTargetPoints, 44)
    }

    func testColorParsing() {
        XCTAssertEqual(TokenColor(cssValue: "#FF0000"), TokenColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(TokenColor(cssValue: "#00000000")?.alpha, 0)
        XCTAssertEqual(TokenColor(cssValue: "rgba(255, 0, 0, 0.5)")?.alpha, 0.5)
        XCTAssertNil(TokenColor(cssValue: "red"))
        XCTAssertNil(TokenColor(cssValue: "#GGGGGG"))
        XCTAssertNil(TokenColor(cssValue: "rgba(300, 0, 0, 1)"))
    }

    func testInvalidColorIsReported() {
        let json = ##"{"color":{"light":{"a":{"$value":"blue"}},"dark":{"a":{"$value":"#000000"}}},"touchTarget":{"minIOS":{"$value":"44pt"}}}"##
        XCTAssertThrowsError(try DesignTokens(data: Data(json.utf8))) { error in
            XCTAssertEqual(error as? DesignTokens.LoadError, .invalidColor(theme: "light", name: "a", value: "blue"))
        }
    }
}
