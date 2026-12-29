import DeweeCore
import DeweeFeatures
import SwiftUI

/// Wake, sleep and stop, and what came of the last press. Nothing shows for a box this person may
/// not control.
struct DevBoxControls: View {
    let box: DevBox
    let store: DevBoxStore
    @Environment(\.theme) private var theme

    private var control: DevBoxStore.Control { store.control(of: box.id) }

    var body: some View {
        let offers = store.offers(for: box)
        if !offers.isEmpty || control.sending != nil || control.note != nil || control.mustReread {
            Section {
                ForEach(offers, id: \.self) { button($0) }
                if let sending = control.sending { progress(sending) }
                if let note = control.note { noteRows(note) }
                if control.mustReread { reread }
            } header: {
                Text("Controls", tableName: "DevBox")
            }
        }
    }

    private func button(_ action: DevBoxAction) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Task {
                    await store.press(action, on: box.id)
                    announce()
                }
            } label: {
                Label {
                    Text(title(action), tableName: "DevBox")
                } icon: {
                    Image(systemName: symbol(action)).accessibilityHidden(true)
                }
                .frame(minHeight: theme.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint(Text(about(action), tableName: "DevBox"))
            Text(about(action), tableName: "DevBox")
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }

    private func progress(_ action: DevBoxAction) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text(sendingTitle(action), tableName: "DevBox").foregroundStyle(theme.ink)
                Text("This can take up to two minutes.", tableName: "DevBox")
                    .font(.footnote)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func noteRows(_ note: DevBoxStore.Note) -> some View {
        let words = DevBoxNoteWords(note.kind)
        VStack(alignment: .leading, spacing: 4) {
            Text(words.title, tableName: "DevBox")
                .font(.body.weight(.medium))
                .foregroundStyle(theme.ink)
            Text(words.body, tableName: "DevBox")
                .font(.callout)
                .foregroundStyle(theme.inkSecondary)
            if note.checksWaiting {
                Text("Finished work on this DevBox still waits for its checks. They run when the DevBox is awake.", tableName: "DevBox")
                    .font(.callout)
                    .foregroundStyle(theme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        if let requestID = note.requestID { TechnicalDetails(requestID: requestID) }
    }

    private var reread: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("The DevBox has to be read again before you do anything else.", tableName: "DevBox")
                .font(.callout)
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await store.reread(box.id) }
            } label: {
                Text("Read again", tableName: "DevBox").frame(minHeight: theme.minimumTouchTarget)
            }
            .buttonStyle(.borderless)
        }
    }

    /// Says what came of a press to someone who does not see the screen.
    private func announce() {
        guard let note = store.control(of: box.id).note else { return }
        AccessibilityNotification.Announcement(DevBoxNoteWords(note.kind).spokenTitle).post()
    }

    private func title(_ action: DevBoxAction) -> LocalizedStringKey {
        switch action {
        case .wake: box.state == .stopped ? "Start" : "Wake"
        case .sleep: "Put to sleep"
        case .stop: "Stop"
        }
    }

    private func about(_ action: DevBoxAction) -> LocalizedStringKey {
        switch action {
        case .wake:
            box.state == .stopped
                ? "It stays off until someone starts it. Once started, it runs until someone puts it to sleep."
                : "Queued work can wake this DevBox too. Once awake, it runs until someone puts it to sleep."
        case .sleep: "Turns the DevBox off for now. Work that is queued for it can wake it again."
        case .stop: "Turns the DevBox off. It stays off until someone starts it, even when work is queued for it."
        }
    }

    private func sendingTitle(_ action: DevBoxAction) -> LocalizedStringKey {
        switch action {
        case .wake: control.pressedState == .stopped ? "Starting the DevBox" : "Waking the DevBox"
        case .sleep: "Putting the DevBox to sleep"
        case .stop: "Stopping the DevBox"
        }
    }

    private func symbol(_ action: DevBoxAction) -> String {
        switch action {
        case .wake: "power"
        case .sleep: "moon.zzz"
        case .stop: "stop.circle"
        }
    }
}

private struct DevBoxNoteWords {
    let title: LocalizedStringKey
    let body: LocalizedStringKey
    /// The title as it is read out.
    let spokenTitle: String

    init(_ kind: DevBoxNoteKind) {
        switch kind {
        case .on:
            title = "The DevBox is on"
            spokenTitle = String(localized: "The DevBox is on", table: "DevBox")
            body = "It runs until someone puts it to sleep. It never goes to sleep by itself."
        case .asleep:
            title = "The DevBox is asleep"
            spokenTitle = String(localized: "The DevBox is asleep", table: "DevBox")
            body = "Work that is queued for it can wake it again."
        case .off:
            title = "The DevBox is stopped"
            spokenTitle = String(localized: "The DevBox is stopped", table: "DevBox")
            body = "It stays off until someone starts it."
        case .taken:
            title = "Your server took the request"
            spokenTitle = String(localized: "Your server took the request", table: "DevBox")
            body = "Check the state above to see where the DevBox is now."
        case .starting:
            title = "The DevBox is starting"
            spokenTitle = String(localized: "The DevBox is starting", table: "DevBox")
            body = "This can take several minutes. This screen checks every few seconds."
        case .slow:
            title = "The DevBox is still starting"
            spokenTitle = String(localized: "The DevBox is still starting", table: "DevBox")
            body = "This is taking longer than usual. Pull down to check again."
        case .startFailed:
            title = "The DevBox didn't start"
            spokenTitle = String(localized: "The DevBox didn't start", table: "DevBox")
            body = "Something went wrong while it was starting. Ask a workspace admin to check it."
        case .kept:
            title = "Nothing was changed"
            spokenTitle = String(localized: "Nothing was changed", table: "DevBox")
            body = "The work on this DevBox was not interrupted."
        case .changed:
            title = "The DevBox had already changed"
            spokenTitle = String(localized: "The DevBox had already changed", table: "DevBox")
            body = "It was no longer in the state you saw, so nothing was done."
        case .busy:
            title = "The DevBox is busy"
            spokenTitle = String(localized: "The DevBox is busy", table: "DevBox")
            body = "Nothing was changed. Try again in a few seconds."
        case .capacity:
            title = "There is no room to turn it on"
            spokenTitle = String(localized: "There is no room to turn it on", table: "DevBox")
            body = "Nothing was changed. Another DevBox has to go to sleep or stop first."
        case .unavailable:
            title = "The DevBox can't be reached right now"
            spokenTitle = String(localized: "The DevBox can't be reached right now", table: "DevBox")
            body = "Nothing was changed. Try again later."
        case .unknown:
            title = "The result isn't known"
            spokenTitle = String(localized: "The result isn't known", table: "DevBox")
            body = "Your request may or may not have worked. It was not sent again."
        case .notRepeated:
            title = "Not done yet"
            spokenTitle = String(localized: "Not done yet", table: "DevBox")
            body = "Your sign-in had to be renewed, and the request was not sent again. If you still want this, press the button again."
        case .notSent:
            title = "Not sent"
            spokenTitle = String(localized: "Not sent", table: "DevBox")
            body = "Nothing was changed. Try again in a moment."
        case .limited:
            title = "Too many requests"
            spokenTitle = String(localized: "Too many requests", table: "DevBox")
            body = "Nothing was changed. Wait a minute, then try again."
        case .signedOut:
            title = "You need to sign in again"
            spokenTitle = String(localized: "You need to sign in again", table: "DevBox")
            body = "Nothing was changed."
        case .signInAgain:
            title = "One more permission needed"
            spokenTitle = String(localized: "One more permission needed", table: "DevBox")
            body = "Nothing was changed. Sign out and sign in again to control DevBoxes on this device."
        case .denied:
            title = "You can't control this DevBox"
            spokenTitle = String(localized: "You can't control this DevBox", table: "DevBox")
            body = "Nothing was changed. Your sign-in or your role doesn't allow it."
        case .gone:
            title = "This DevBox can't be found"
            spokenTitle = String(localized: "This DevBox can't be found", table: "DevBox")
            body = "Nothing was changed. It may have been removed, or it isn't shared with you any more."
        case .unavailableHere:
            title = "DevBoxes aren't available here now"
            spokenTitle = String(localized: "DevBoxes aren't available here now", table: "DevBox")
            body = "Nothing was changed. They may have been turned off for this workspace."
        case .refused:
            title = "Your server didn't accept this"
            spokenTitle = String(localized: "Your server didn't accept this", table: "DevBox")
            body = "Nothing was changed. Check the state above before you try again."
        }
    }
}
