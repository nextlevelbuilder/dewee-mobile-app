@testable import Dewee
import DeweeAuth
import DeweeFeatures
import DeweeNetworking
import SwiftUI
import UIKit
import XCTest

/// The app on screen: the real root view, stores and relay client in a key window, with
/// `SampleWorkspace` answering in place of a server. Test-only.
@MainActor
final class Stage {
    struct NotFound: Error, CustomStringConvertible {
        let description: String
    }

    let relay = FakeRelay()
    let sample: SampleWorkspace
    let model: AppModel
    let navigator = ShellNavigator()
    let host: UIHostingController<AnyView>
    private let scene: UIWindowScene
    private let window: UIWindow

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Where `scripts/render-screens.sh` collects the pictures; without it no screen is rendered.
    static func renderDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["DEWEE_RENDER_DIR"], !path.isEmpty else {
            throw XCTSkip("Screens are rendered by scripts/render-screens.sh")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// `setUp` changes the sample before the app asks for anything.
    init(
        signedIn: Bool = true, allowsAI: Bool = true, turnsPad: Bool = true, timeZone: TimeZone = .current,
        setUp: (Stage) -> Void = { _ in }
    ) async throws {
        AccessibilityTree.turnOn()
        sample = SampleWorkspace(vietnamese: Bundle.main.preferredLocalizations.first == "vi")
        sample.serve(relay)

        let base = URL(string: "https://relay.example.invalid/api/client/v1")!
        let client = RelayClient(configuration: try RelayConfiguration(baseURL: base, clientID: "dewee-ios"), transport: relay)
        let endpoint = NoTokenEndpoint()
        let flow = SignInFlow(
            relayBaseURL: base, clientID: "dewee-ios", redirectURI: "https://sso.example.invalid/mobile/callback",
            authenticator: NoAuthenticator(), endpoint: endpoint)
        let defaults = UserDefaults(suiteName: "dewee.screens.\(UUID().uuidString)")!
        model = AppModel(
            client: client, signInFlow: flow,
            session: AuthSession(store: MemoryTokenStore(signedIn ? .sample : nil), endpoint: endpoint),
            defaults: defaults,
            links: AppLinks(support: URL(string: "https://dewee.sh/contact"), privacy: URL(string: "https://dewee.sh/privacy")))
        if allowsAI {
            for id in [SampleWorkspace.home, SampleWorkspace.other] { model.consent.setAllowed(true, workspaceID: id) }
        }

        scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let theme = Theme.bundled()
        host = UIHostingController(rootView: AnyView(
            RootView(navigator: navigator)
                .environment(model)
                .environment(\.theme, theme)
                .environment(\.timeZone, timeZone)
                .tint(theme.accent)))
        window = UIWindow(windowScene: scene)
        window.rootViewController = host
        setUp(self)
        window.makeKeyAndVisible()
        if Self.isPad && turnsPad { await turnToLandscape() }
        await model.start()
        if signedIn { try await wait("the workspace") { self.model.shell?.open != nil } }
        try await Task.sleep(for: .milliseconds(300))
    }

    func close() {
        host.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: Acting

    func open() throws -> OpenWorkspace { try XCTUnwrap(model.shell?.open) }

    /// Chooses `step` in its tab, like a tap in the list.
    func show(_ step: ShellStep) {
        navigator.selection = step.tab
        navigator.choose(step)
    }

    /// Opens the first chat of the sample with its messages.
    func openChat() async throws -> ChatConversation {
        let store = try XCTUnwrap(model.chat(in: try open()))
        try await see(sample.titles[0])
        let conversation = store.conversation(sessionKey: SampleWorkspace.chat)
        show(.chat(ChatRoute(conversationID: conversation.id)))
        try await wait("the messages") { conversation.historyLoaded }
        return conversation
    }

    func wait(_ what: String, for limit: TimeInterval = 10, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(limit)
        while !done() {
            guard Date() < end else { throw NotFound(description: "waited for \(what); on screen: \(words())") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Waits for text the app shows. `key` is a key of the String Catalog or text of the sample.
    func see(_ key: String) async throws {
        try await wait("“\(text(key))”") { self.element(key) != nil }
    }

    /// Like `see`, for text that may be further below: a list builds only the rows near the screen.
    func find(_ key: String) async throws {
        try await search("“\(text(key))” is nowhere on this screen") { self.element(key) != nil }
        scrollToTop()
    }

    /// Presses the control that says `key`, scrolling to it when it is further below.
    func tap(_ key: String) async throws {
        try await search("nothing to press says “\(text(key))”") {
            guard let element = self.element(key, pressable: true),
                  !element.accessibilityTraits.contains(.notEnabled) else { return false }
            return element.accessibilityActivate() || Self.press(element)
        }
    }

    /// Tries here for a while, then goes down page by page and starts over at the top.
    private func search(_ failure: String, for limit: TimeInterval = 20, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            for _ in 0..<5 {
                if done() { return }
                try await Task.sleep(for: .milliseconds(200))
            }
            if !scrollDown() { scrollToTop() }
        }
        throw NotFound(description: "\(failure); on screen: \(words())")
    }

    /// Opens the menu of the button in the navigation bar that says `key`. False when the system does not.
    func openMenu(_ key: String) async throws -> Bool {
        try await see(key)
        let wanted = text(key)
        let button = views(UIControl.self).first { control in
            control.accessibilityLabel?.contains(wanted) == true
                || AccessibilityTree.elements(in: control).contains { $0.accessibilityLabel?.contains(wanted) == true }
        }
        guard #available(iOS 17.4, *), let button else { return false }
        button.performPrimaryAction()
        try await Task.sleep(for: .milliseconds(700))
        return true
    }

    func type(_ words: String) async throws {
        try await wait("a text field") { !self.views(UITextField.self).isEmpty }
        let field = try XCTUnwrap(views(UITextField.self).last)
        field.becomeFirstResponder()
        field.insertText(words)
    }

    /// The next part of a long screen; false at its end.
    @discardableResult
    func scrollDown() -> Bool {
        guard let scroll = mainScrollView() else { return false }
        let page = scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
        let last = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        guard scroll.contentOffset.y < last - 24 else { return false }
        scroll.setContentOffset(CGPoint(x: 0, y: min(scroll.contentOffset.y + page * 0.85, last)), animated: false)
        return true
    }

    func scrollToTop() {
        guard let scroll = mainScrollView() else { return }
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
    }

    private func mainScrollView() -> UIScrollView? {
        views(UIScrollView.self)
            .filter {
                let shown = $0.bounds.height - $0.adjustedContentInset.top - $0.adjustedContentInset.bottom
                return !($0 is UITextView) && $0.bounds.height > 200 && $0.contentSize.height > shown
            }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    // MARK: Pictures

    /// Saves what the screen shows, then up to `pages` - 1 further parts of a long screen.
    func picture(_ name: String, pages: Int = 1) async throws {
        try await Task.sleep(for: .milliseconds(900))
        try await save(name)
        guard pages > 1 else { return }
        for page in 2...pages where scrollDown() {
            try await Task.sleep(for: .milliseconds(500))
            try await save("\(name)-\(page)")
        }
    }

    /// The script takes a real screenshot when it sees the request file, so materials, alerts and the
    /// status bar are in it. When it cannot, the window draws itself.
    private func save(_ name: String) async throws {
        let directory = try Self.renderDirectory()
        let picture = directory.appendingPathComponent("\(name).png")
        if !isForcedToLandscape {
            let request = directory.appendingPathComponent("\(name).want")
            try Data().write(to: request)
            for _ in 0..<300 {
                if FileManager.default.fileExists(atPath: picture.path) { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            print("DEWEE-SCREENS no screenshot of \(name)")
            try? FileManager.default.removeItem(at: request)
        }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: picture)
    }

    // MARK: Landscape

    /// The window has a landscape size although the scene did not turn.
    private var isForcedToLandscape = false
    /// A simulator that did not turn once does not turn for the next test either.
    private static var staysPortrait = false

    private var isLandscape: Bool { scene.effectiveGeometry.interfaceOrientation.isLandscape }

    private func turnToLandscape() async {
        for attempt in 0..<2 where !Self.staysPortrait {
            if isLandscape { return }
            if attempt == 1 { UIDevice.current.setValue(UIDeviceOrientation.landscapeLeft.rawValue, forKey: "orientation") }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                print("DEWEE-SCREENS landscape refused: \(error.localizedDescription)")
            }
            host.setNeedsUpdateOfSupportedInterfaceOrientations()
            for _ in 0..<30 where !isLandscape { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard !isLandscape else { return }
        print("DEWEE-SCREENS drawing in a landscape window")
        isForcedToLandscape = true
        Self.staysPortrait = true
        let size = scene.screen.bounds.size
        window.frame = CGRect(x: 0, y: 0, width: max(size.width, size.height), height: min(size.width, size.height))
    }

    // MARK: Reading the screen

    /// Catalog keys are English, so a sample text comes back unchanged.
    private func text(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

    /// The front screen first: a sheet or alert covers what is behind it.
    private func roots() -> [UIView] {
        var roots: [UIView] = [window]
        var front: UIViewController = host
        while let next = front.presentedViewController, !next.isBeingDismissed {
            front = next
            roots.insert(next.view, at: 0)
        }
        return roots
    }

    private func element(_ key: String, pressable: Bool = false) -> NSObject? {
        let wanted = text(key)
        for root in roots() {
            let found = AccessibilityTree.elements(in: root).filter {
                !pressable || $0.accessibilityTraits.contains(.button) || $0 is UIControl
            }
            if let exact = found.first(where: { $0.accessibilityLabel == wanted }) { return exact }
            if let part = found.first(where: { $0.accessibilityLabel?.contains(wanted) == true }) { return part }
        }
        return nil
    }

    private func words() -> String {
        let labels = AccessibilityTree.elements(in: roots()[0]).compactMap(\.accessibilityLabel)
        return String(labels.joined(separator: " | ").prefix(1_200))
    }

    private func views<Kind: UIView>(_ kind: Kind.Type) -> [Kind] {
        var found: [Kind] = []
        func collect(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let match = view as? Kind { found.append(match) }
            view.subviews.forEach(collect)
        }
        collect(roots()[0])
        return found
    }

    private static func press(_ element: NSObject) -> Bool {
        guard let control = element as? UIControl, control.isEnabled else { return false }
        control.sendActions(for: .touchUpInside)
        return true
    }
}

/// The accessibility tree, read inside the process: the same labels VoiceOver reads. Test-only.
@MainActor
private enum AccessibilityTree {
    /// SwiftUI builds its tree only while something asks for it; this is the switch UI tests use.
    static func turnOn() {
        typealias Switch = @convention(c) (Int32) -> Void
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LOCAL | RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else {
            return XCTFail("The accessibility tree cannot be turned on")
        }
        unsafeBitCast(symbol, to: Switch.self)(1)
    }

    static func elements(in root: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        var seen: Set<ObjectIdentifier> = []
        var kept: [NSObject] = []  // An element made on demand must outlive its identifier.
        func visit(_ object: NSObject) {
            guard kept.count < 4_000, seen.insert(ObjectIdentifier(object)).inserted else { return }
            kept.append(object)
            let view = object as? UIView
            if let view, view.isHidden || view.alpha < 0.01 { return }
            if object.isAccessibilityElement { found.append(object) }
            for case let child as NSObject in object.accessibilityElements ?? [] { visit(child) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<min(count, 400) {
                    if let child = object.accessibilityElement(at: index) as? NSObject { visit(child) }
                }
            }
            view?.subviews.forEach(visit)
        }
        visit(root)
        return found
    }
}

private extension Credentials {
    static let sample = Credentials(
        accessToken: "dfa_SYNTHETIC", refreshToken: "dfr_SYNTHETIC", accessTokenExpiresAt: Date().addingTimeInterval(86_400),
        scope: "workspaces chat work usage knowledge connectors devices search workspace_controls")
}

private final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    // @unchecked: state guarded by `lock`.
    private let lock = NSLock()
    private var stored: Credentials?

    init(_ stored: Credentials?) { self.stored = stored }

    func load() throws -> Credentials? { lock.withLock { stored } }
    func save(_ credentials: Credentials) throws { lock.withLock { stored = credentials } }
    func clear() throws { lock.withLock { stored = nil } }
}

private struct NoTokenEndpoint: TokenEndpoint {
    func exchange(code: String, verifier: String, redirectURI: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func refresh(refreshToken: String) async throws -> TokenGrant { throw URLError(.unsupportedURL) }
    func revoke(token: String) async throws {}
}

private struct NoAuthenticator: WebAuthenticator {
    func authenticate(authorizeURL: URL, redirectURI: URL) async throws -> URL { throw SignInError.cancelled }
}
