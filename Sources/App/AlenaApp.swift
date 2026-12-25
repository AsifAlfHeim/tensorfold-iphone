import SwiftUI

@main
struct AlenaApp: App {
    @StateObject private var store = MissionControlStore()
    @StateObject private var layout = LayoutCoordinator(defaults: .standard)
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(layout)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { store.startPolling() } else if phase == .background { store.stopPolling() }
                }
        }
    }
}
