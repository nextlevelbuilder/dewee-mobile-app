import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Correlation headers sent on every relay call: `X-Request-Id` (UUIDv4, which the relay echoes in
/// its logs today) and a W3C `traceparent` so traces join once the relay forwards it (dewee#4258).
public struct RequestCorrelation: Equatable, Sendable {
    public static let requestIDHeader = "X-Request-Id"
    public static let traceparentHeader = "traceparent"

    public let requestID: String
    public let traceparent: String

    public init(requestID: String, traceparent: String) {
        self.requestID = requestID
        self.traceparent = traceparent
    }

    /// A fresh random request id and a sampled root trace context (W3C Trace Context level 1).
    public static func make() -> RequestCorrelation {
        RequestCorrelation(
            requestID: UUID().uuidString.lowercased(),
            traceparent: "00-\(nonZeroHex(byteCount: 16))-\(nonZeroHex(byteCount: 8))-01"
        )
    }

    /// Lowercase hex of `byteCount` random bytes; the all-zero value is invalid in Trace Context.
    static func nonZeroHex(byteCount: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        while true {
            let bytes = (0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
            if bytes.contains(where: { $0 != 0 }) {
                return bytes.map { String(format: "%02x", $0) }.joined()
            }
        }
    }

    func apply(to request: inout URLRequest) {
        request.setValue(requestID, forHTTPHeaderField: Self.requestIDHeader)
        request.setValue(traceparent, forHTTPHeaderField: Self.traceparentHeader)
    }
}
