import Foundation

/// The relay error envelope `{"error": {"code", "message", "retry_after_seconds"?, "details"?}}`.
/// `details` is free-form and not decoded.
public struct RelayErrorEnvelope: Decodable, Equatable, Sendable {
    public struct Body: Decodable, Equatable, Sendable {
        public let code: String
        public let message: String
        public let retryAfterSeconds: Int?

        enum CodingKeys: String, CodingKey {
            case code, message
            case retryAfterSeconds = "retry_after_seconds"
        }

        public init(code: String, message: String, retryAfterSeconds: Int? = nil) {
            self.code = code
            self.message = message
            self.retryAfterSeconds = retryAfterSeconds
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try container.decode(String.self, forKey: .code)
            message = (try? container.decodeIfPresent(String.self, forKey: .message)) ?? ""
            retryAfterSeconds = try? container.decodeIfPresent(Int.self, forKey: .retryAfterSeconds)
        }
    }

    public let error: Body

    public init(error: Body) {
        self.error = error
    }
}
