import DeweeCore
import Foundation

/// A failure that knows which `RelayError` it is.
public protocol RelayFailure: Error {
    var relayError: RelayError { get }
}

extension RelayError: RelayFailure {
    public var relayError: RelayError { self }
}

/// The relay refused a decision and said why, with the live state of what it was about. Nothing was
/// done by this request; `live` is what to show now.
public struct RelayRefusal<Live: Decodable & Equatable & Sendable>: RelayFailure, Equatable {
    /// The plain error, with its code and request id.
    public let relayError: RelayError
    /// Machine-readable; the set may grow.
    public let reason: String?
    /// The subject as it stands now, when the relay sent it.
    public let live: Live?
    /// Earlier approvals of the same command whose run has no known result.
    public let priorApprovals: [PriorApproval]

    public init(relayError: RelayError, reason: String?, live: Live?, priorApprovals: [PriorApproval] = []) {
        self.relayError = relayError
        self.reason = reason
        self.live = live
        self.priorApprovals = priorApprovals
    }

    public var requestID: String? { relayError.requestID }

    public var code: String? {
        guard case .server(_, let code, _, _, _) = relayError else { return nil }
        return code
    }

    /// Nil when the answer is an ordinary error.
    init?(status: Int, body: Data, liveKey: String, error: RelayError) {
        guard case .server = error, let answer = try? JSONDecoder().decode(JSONValue.self, from: body) else { return nil }
        let details = answer["error"]?["details"]
        let reason = details?["reason"]?.nonEmptyString
        guard status == 409 || reason != nil else { return nil }
        let decoder = JSONDecoder()
        decoder.userInfo[liveKeyInfo] = liveKey
        self.init(
            relayError: error, reason: reason,
            live: (try? decoder.decode(LiveHolder<Live>.self, from: body))?.live,
            priorApprovals: (details?["prior_approvals"]?.arrayValue ?? []).compactMap { prior in
                prior["id"]?.nonEmptyString.map {
                    PriorApproval(id: $0, executedAt: RelayTime(epoch: prior["executed_at"]?.numberValue ?? 0))
                }
            }
        )
    }
}

private let liveKeyInfo = CodingUserInfoKey(rawValue: "live")!

/// Reads the live subject beside `error`, or inside its details where a closed team review puts it;
/// one that cannot be read leaves the refusal without it.
private struct LiveHolder<Live: Decodable>: Decodable {
    let live: Live?

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        guard let key = decoder.userInfo[liveKeyInfo] as? String else { live = nil; return }
        let subject = Key(stringValue: key)
        if let beside = try? container.decode(Live.self, forKey: subject) {
            live = beside
        } else {
            live = try? container.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "error"))
                .nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "details"))
                .decode(Live.self, forKey: subject)
        }
    }
}

public typealias ApprovalRefusal = RelayRefusal<ApprovalLiveState>
public typealias InteractionRefusal = RelayRefusal<InteractionCaseDetail>
public typealias WorkTaskRefusal = RelayRefusal<WorkTask>
public typealias TeamTaskRefusal = RelayRefusal<TeamTask>
