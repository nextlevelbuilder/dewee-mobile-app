@testable import DeweeNetworking
import XCTest

final class RelayConfigurationTests: XCTestCase {
    func testReadsInfoDictionary() throws {
        let config = try RelayConfiguration(infoDictionary: [
            "DeweeRelayBaseURL": "https://relay.staging.example.invalid/api/client/v1",
            "DeweeOAuthClientID": "",
        ])
        XCTAssertEqual(config.baseURL.host, "relay.staging.example.invalid")
        XCTAssertEqual(config.clientID, "")
    }

    func testRejectsMissingOrUnsafeBaseURL() {
        XCTAssertThrowsError(try RelayConfiguration(infoDictionary: [:])) {
            XCTAssertEqual($0 as? RelayConfiguration.ConfigurationError, .missing(key: "DeweeRelayBaseURL"))
        }
        for bad in ["http://relay.example.invalid", "https://", "https://u:p@relay.example.invalid", "https://relay.example.invalid/?x=1", "https:"] {
            XCTAssertThrowsError(try RelayConfiguration(infoDictionary: ["DeweeRelayBaseURL": bad]), bad)
        }
    }

    func testTraceparentIsNeverAllZero() {
        for _ in 0..<100 {
            XCTAssertNotEqual(RequestCorrelation.nonZeroHex(byteCount: 1), "00")
        }
    }
}
