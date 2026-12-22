import SwiftUI

@main
struct AubeApp: App {
    @Environment(\.scenePhase) private var phase
    private let model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .tint(Theme.accent)
        }
        .onChange(of: phase) {
            if phase == .background { model.cancelTest() }
        }
    }
}
