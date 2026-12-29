import DeweeFeatures
import SwiftUI

/// A screen under DevBoxes.
enum DevBoxRoute: Hashable {
    case box(id: String)
}

struct DevBoxRouteScreen: View {
    let route: DevBoxRoute
    let open: OpenWorkspace
    @Environment(AppModel.self) private var model

    var body: some View {
        StillOpen(open: open) {
            let state = MoreEntry.devboxes.state(in: open.context)
            if state.isUsable {
                switch route {
                case .box(let id):
                    DevBoxScreen(id: id, open: open).id(id)
                }
            } else {
                CapabilityUnavailableView(state: state, isAskedAtSignIn: model.asksAtSignIn(MoreEntry.devboxes.scope))
            }
        }
        .navigationTitle(Text("DevBox", tableName: "DevBox"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
