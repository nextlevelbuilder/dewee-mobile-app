import DeweeAuth
import SwiftUI

/// Sign-in entry. It offers sign-in when the build has a mobile OAuth client and the OS can return
/// to its https callback; the server's own refusals arrive as a failed sign-in with one sentence.
struct SignInView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        serverState
            .safeAreaInset(edge: .top) {
                if let notice = model.sessionNotice {
                    Label(noticeText(notice), systemImage: "info.circle")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .accessibilityElement(children: .combine)
                }
            }
    }

    private func noticeText(_ notice: AppModel.SessionNotice) -> LocalizedStringKey {
        switch notice {
        case .storedSignInUnreadable: "Your saved sign-in couldn't be read on this device. Sign in again."
        case .sessionEnded: "You were signed out by the server. Sign in again to continue."
        }
    }

    @ViewBuilder
    private var serverState: some View {
        switch model.server {
        case .checking:
            ProgressView("Checking the server…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .misconfigured:
            StateView(
                systemImage: "wrench.and.screwdriver",
                title: "This build has no server set",
                message: "The relay address in the build configuration is missing or not https."
            )
        case .offline(let requestID):
            StateView(
                systemImage: "wifi.slash",
                title: "You're offline",
                message: "Dewee can't reach the server. Check your connection and try again.",
                requestID: requestID,
                actionTitle: "Try again",
                action: retry
            )
        case .noClientAPI(let requestID):
            StateView(
                systemImage: "questionmark.circle",
                title: "This server doesn't support the Dewee app",
                message: "The address answered, but it doesn't offer Dewee sign-in for apps.",
                requestID: requestID,
                actionTitle: "Try again",
                action: retry
            )
        case .failed(_, let requestID):
            StateView(
                systemImage: "exclamationmark.triangle",
                title: "Something went wrong",
                message: "The server couldn't answer right now. Try again in a moment.",
                requestID: requestID,
                actionTitle: "Try again",
                action: retry
            )
        case .ready(_, .notConfigured):
            StateView(
                systemImage: "wrench.and.screwdriver",
                title: "This build isn't set up for sign-in",
                message: "The app's sign-in settings are missing from this build. You can keep using Dewee on the web and desktop."
            )
        case .ready(_, .systemUpdateRequired):
            StateView(
                systemImage: "arrow.down.app",
                title: "Update iOS to sign in",
                message: "Signing in to Dewee needs iOS 17.4 or later. Update in Settings › General › Software Update, then come back."
            )
        case .ready(_, .available):
            signInReady
        }
    }

    @ViewBuilder
    private var signInReady: some View {
        switch model.signInPhase {
        case .idle:
            StateView(
                systemImage: "person.crop.circle",
                title: "Sign in to Dewee",
                message: "Use your existing Dewee account. Sign-in opens in a secure system browser sheet.",
                actionTitle: "Sign in",
                action: { Task { await model.signIn() } }
            )
        case .inProgress:
            ProgressView("Signing in…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message, let requestID):
            StateView(
                systemImage: "exclamationmark.triangle",
                title: LocalizedStringKey(message),
                message: "Nothing was changed. You can try again.",
                requestID: requestID,
                actionTitle: "Try again",
                action: { Task { await model.signIn() } }
            )
        }
    }

    private func retry() {
        Task { await model.refreshServer() }
    }
}
