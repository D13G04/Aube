import SwiftUI

@main
struct AubeApp: App {
    @Environment(\.scenePhase) private var phase
    /// Les tests unitaires ne doivent pas démarrer HomeKit ni sa demande d'autorisation.
    private let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if !isTesting {
                RootView(model: .shared)
                    .tint(Theme.accent)
            }
        }
        .onChange(of: phase) {
            if phase == .active, !isTesting { Task { await AppModel.shared.restoreSkippedDay() } }
            if phase == .background, !isTesting { AppModel.shared.cancelTest() }
        }
    }
}
