import BackgroundTasks
import Foundation

/// Lets iOS finish a chapter's pictures while the app is in the background, when it sees fit.
enum SceneBackgroundTask {
    static let identifier = "com.asifalfheim.tensorfold.scene-render"

    /// Must run before the app finishes launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            let work = Task { @MainActor in
                await SceneStudio.shared.renderInBackground()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = {
                work.cancel()
                Task { @MainActor in SceneStudio.shared.stopRendering() }
            }
        }
    }

    static func schedule() {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = false
        // The render guard pauses below 30 percent off the charger, so power is not required to start.
        request.requiresExternalPower = false
        // Fails in the Simulator and when the user turned background refresh off; reading still renders.
        try? BGTaskScheduler.shared.submit(request)
    }
}
