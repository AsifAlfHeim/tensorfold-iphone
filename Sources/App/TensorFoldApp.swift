import SwiftUI

@main
struct TensorFoldApp: App {
    // Only for the background model download: the system hands finished transfers to the app delegate.
    @UIApplicationDelegateAdaptor(TensorFoldAppDelegate.self) private var appDelegate

    /// Created once for the process so chat, streaming, voice and place survive every layout swap.
    @StateObject private var model = AppModel()

    init() {
        SceneBackgroundTask.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}
