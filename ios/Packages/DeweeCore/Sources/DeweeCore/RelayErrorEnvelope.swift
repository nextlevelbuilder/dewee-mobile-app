import Foundation

/// The relay error envelope `{"error": {"code", "message", "retry_after_seconds"?, "details"?}}`.
/// `details` is free-form; only its machine-readable `reason` is kept.
public struct RelayErrorEnvelope: Decodable, Equatable, Sendable {
    public struct Body: Decodable, Equatable, Sendable {
        public let code: String
        public let message: String
        public let retryAfterSeconds: Int?
        /// `details.reason`: why, as a machine code that may be new to this app.
        public let reason: String?

        enum CodingKeys: String, CodingKey {
            case code, message, details
            case retryAfterSeconds = "retry_after_seconds"
        }

        public init(code: String, message: String, retryAfterSeconds: Int? = nil, reason: String? = nil) {
            self.code = code
            self.message = message
            self.retryAfterSeconds = retryAfterSeconds
            self.reason = reason
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try container.decode(String.self, forKey: .code)
            message = (try? container.decodeIfPresent(String.self, forKey: .message)) ?? ""
            retryAfterSeconds = try? container.decodeIfPresent(Int.self, forKey: .retryAfterSeconds)
            reason = container.readable([String: JSONValue].self, .details)?["reason"]?.nonEmptyString
        }
    }

    public let error: Body

    public init(error: Body) {
        self.error = error
    }
}
