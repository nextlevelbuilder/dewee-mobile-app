import DeweeCore
import DeweeFeatures
import SwiftUI

/// Content that only means something in the workspace it was opened from. Another window can change
/// the workspace while this is on screen; then nothing of the earlier one stays.
struct StillOpen<Content: View>: View {
    let open: OpenWorkspace
    @ViewBuilder let content: () -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if let current = model.shell?.open, current === open {
            content()
        } else {
            StateView(
                systemImage: "building.2",
                title: "This workspace is no longer open",
                message: "Go back and open this again from the workspace you are in now."
            )
        }
    }
}

/// A read that failed, inside a list: what it means, a way to try again and the request id.
struct SectionFailure: View {
    let failure: LoadFailure
    let retry: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(message)
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: failure.kind == .offline ? "wifi.slash" : "exclamationmark.triangle")
                    .foregroundStyle(theme.warning)
            }
            Button(action: retry) {
                Text("Try again").frame(minHeight: theme.minimumTouchTarget)
            }
            if let requestID = failure.requestID {
                RequestIDLabel(requestID: requestID)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }

    private var message: LocalizedStringKey {
        switch failure.kind {
        case .offline:
            "Dewee can't reach the server. Check your connection and try again."
        case .signedOut, .notMember:
            "Your sign-in or your role in this workspace changed. Check again, or sign out and sign in again."
        case .denied:
            "The server doesn't allow this for your account in this workspace."
        case .notFound:
            "It was removed, or you can no longer see it."
        case .unsupported:
            "This server doesn't offer this in the app yet. You can use it in Dewee on the web."
        case .invalid, .conflict, .rateLimited, .unavailable, .unknown:
            "The server couldn't answer right now. Try again in a moment."
        }
    }
}

/// One read as part of a list: what was read, why it could not be, or that it is under way.
struct LiveReadRows<Value: Sendable, Content: View>: View {
    let read: LiveRead<Value>
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value = read.value {
            if let failure = read.failure {
                StaleNotice(failure: failure, retry: retry)
            }
            content(value)
        } else if let failure = read.failure, !read.isLoading {
            SectionFailure(failure: failure, retry: retry)
        } else {
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func retry() {
        Task { await read.refresh() }
    }
}

struct ShowMoreButton: View {
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("Show more")
                if isLoading { ProgressView() }
            }
            .frame(minHeight: 44)
        }
        .disabled(isLoading)
    }
}

/// An empty part of a list: what is missing and what would put something there.
struct EmptyNote: View {
    let title: LocalizedStringKey
    var message: LocalizedStringKey?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: theme.minimumTouchTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Internal names and ids, closed until someone asks for them.
struct TechnicalDetails: View {
    struct Line: Identifiable {
        let title: LocalizedStringKey
        let value: String
        var id: String { value }
    }

    let lines: [Line]

    var body: some View {
        DisclosureGroup("Technical details") {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(verbatim: line.value)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(minHeight: 44)
    }
}

enum MoreFormat {
    static func count(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    /// Small amounts keep up to four digits, so spend is never shown as nothing.
    static func money(_ value: Double, _ currency: String) -> String {
        value.formatted(.currency(code: currency).precision(.fractionLength(2...4)))
    }

    /// A date and time in UTC, the clock usage and spend caps run on.
    static func utc(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? style.timeZone
        return date.formatted(style)
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
