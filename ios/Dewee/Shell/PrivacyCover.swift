import SwiftUI
import UIKit

/// Covers the window while its scene is inactive, so the app switcher and the snapshot iOS keeps
/// never show chats or tasks. The cover is a window of its own: it lies above sheets and alerts too.
struct PrivacyCover: UIViewRepresentable {
    let isEnabled: Bool

    func makeUIView(context: Context) -> PrivacyCoverAnchor { PrivacyCoverAnchor() }

    func updateUIView(_ view: PrivacyCoverAnchor, context: Context) {
        view.isCoverEnabled = isEnabled
    }

    static func dismantleUIView(_ view: PrivacyCoverAnchor, coordinator: ()) {
        view.isCoverEnabled = false
    }
}

/// An empty view that knows which scene it is in and covers that scene.
final class PrivacyCoverAnchor: UIView {
    var isCoverEnabled = false {
        didSet {
            guard isCoverEnabled else { return uncover() }
            // Turned on while the app is already leaving the screen: that notification is gone.
            if let observedScene, observedScene.activationState != .foregroundActive { coverScene() }
        }
    }

    private var cover: UIWindow?
    private weak var observedScene: UIWindowScene?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        guard observedScene !== window?.windowScene else { return }
        NotificationCenter.default.removeObserver(self)
        uncover()
        observedScene = window?.windowScene
        guard let observedScene else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneWillDeactivate), name: UIScene.willDeactivateNotification, object: observedScene)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: observedScene)
    }

    @objc private func sceneWillDeactivate() { coverScene() }

    private func coverScene() {
        guard isCoverEnabled, cover == nil, let observedScene else { return }
        let window = UIWindow(windowScene: observedScene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: PrivacyCoverContent(theme: Theme.bundled()))
        window.isHidden = false
        cover = window
    }

    @objc private func sceneDidActivate() { uncover() }

    private func uncover() {
        cover?.isHidden = true
        cover = nil
    }
}

private struct PrivacyCoverContent: View {
    let theme: Theme

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .accessibilityHidden(true)
            Text(verbatim: "Dewee").font(.title3.weight(.semibold))
        }
        .foregroundStyle(theme.inkSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.paper.ignoresSafeArea())
    }
}
