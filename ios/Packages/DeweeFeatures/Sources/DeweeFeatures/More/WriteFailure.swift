import DeweeAuth
import DeweeNetworking

extension DecisionResult {
    /// Like `init(failure:)`, but without a usable sign-in the request never left, so that is a
    /// refusal and not an unknown outcome.
    init(writeFailure error: Error) {
        if error is AuthError {
            let failure = LoadFailure(error)
            self.init(outcome: .refused(failure.kind, reason: failure.code), requestID: failure.requestID)
        } else {
            self.init(failure: error)
        }
    }
}
