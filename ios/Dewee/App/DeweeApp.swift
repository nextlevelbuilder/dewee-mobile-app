import SwiftUI

@main
struct DeweeApp: App {
    @State private var model = AppModel.live(infoDictionary: Bundle.main.infoDictionary ?? [:])
    private let theme = Theme.bundled()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(\.theme, theme)
                .tint(theme.accent)
                .task { await model.start() }
        }
    }
}
