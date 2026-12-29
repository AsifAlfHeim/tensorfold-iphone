import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class AlenaPushBridge {
    static let shared = AlenaPushBridge()

    private weak var store: MissionControlStore?
    private var pendingToken: (Data, APNsEnvironment, String?)?
    private var pendingError: String?

    static var currentEnvironment: APNsEnvironment {
        #if DEBUG
        return .sandbox
        #else
        return .production
        #endif
    }

    func attach(store: MissionControlStore) {
        self.store = store
        if let (data, env, label) = pendingToken {
            pendingToken = nil
            store.handleDeviceToken(data, environment: env, label: label)
        }
        if let err = pendingError {
            pendingError = nil
            store.handlePushRegistrationError(err)
        }
        refreshAuthorizationStatus()
    }

    func refreshAuthorizationStatus() {
        guard !LaunchConfiguration().isUITesting else { return }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            // Read the status here: UNNotificationSettings is not Sendable.
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                guard let self, let store = self.store else { return }
                switch status {
                case .authorized, .provisional, .ephemeral:
                    store.updatePushAuthorization(granted: true, denied: false)
                    UIApplication.shared.registerForRemoteNotifications()
                    await store.syncDeviceRegistrationIfNeeded()
                case .denied:
                    store.updatePushAuthorization(granted: false, denied: true)
                case .notDetermined:
                    store.updatePushAuthorization(granted: false, denied: false)
                @unknown default:
                    store.updatePushAuthorization(granted: false, denied: false)
                }
            }
        }
    }

    func requestAuthorization(store passedStore: MissionControlStore? = nil) {
        if let passedStore {
            self.store = passedStore
        }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            // Read the status here: UNNotificationSettings is not Sendable.
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .denied:
                    self.store?.updatePushAuthorization(granted: false, denied: true)
                case .authorized, .provisional, .ephemeral:
                    self.store?.updatePushAuthorization(granted: true, denied: false)
                    UIApplication.shared.registerForRemoteNotifications()
                    await self.store?.syncDeviceRegistrationIfNeeded()
                default:
                    self.promptForAuthorization()
                }
            }
        }
    }

    private func promptForAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, error in
            Task { @MainActor [weak self] in
                guard let self, let store = self.store else { return }
                if let error {
                    store.handlePushRegistrationError(error.localizedDescription)
                    return
                }
                // A refusal comes back as granted == false with no error; surface it as denied.
                store.updatePushAuthorization(granted: granted, denied: !granted)
                if granted {
                    UIApplication.shared.registerForRemoteNotifications()
                    await store.syncDeviceRegistrationIfNeeded()
                }
            }
        }
    }

    func didRegister(tokenData: Data) {
        let env = Self.currentEnvironment
        let label = UIDevice.current.name
        if let store {
            store.handleDeviceToken(tokenData, environment: env, label: label)
        } else {
            pendingToken = (tokenData, env, label)
        }
    }

    func didFailToRegister(error: Error) {
        let msg = error.localizedDescription
        if let store {
            store.handlePushRegistrationError(msg)
        } else {
            pendingError = msg
        }
    }
}

final class AlenaAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !LaunchConfiguration().isUITesting { UNUserNotificationCenter.current().delegate = self }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            AlenaPushBridge.shared.didRegister(tokenData: deviceToken)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            AlenaPushBridge.shared.didFailToRegister(error: error)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
}

@main
struct AlenaApp: App {
    @UIApplicationDelegateAdaptor(AlenaAppDelegate.self) private var appDelegate
    @StateObject private var store: MissionControlStore
    @StateObject private var layout: LayoutCoordinator
    @StateObject private var fleetManager: FleetManagerViewModel
    private let launch = LaunchConfiguration()

    init() {
        let launch = LaunchConfiguration()
        if launch.forceDemo {
            // Isolated, throwaway defaults + in-memory key: deterministic demo data, no network, no real Keychain.
            let suite = "alena.uitest"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            defaults.set(try? JSONEncoder().encode(MissionControlSettings.default), forKey: "alena.missioncontrol.settings")
            _store = StateObject(wrappedValue: MissionControlStore(defaults: defaults, secrets: InMemorySecretStore()))
            _layout = StateObject(wrappedValue: LayoutCoordinator(defaults: nil))
            _fleetManager = StateObject(wrappedValue: FleetManagerViewModel(snapshot: DemoFleetManager.snapshot()))
            if launch.isUITesting { UIView.setAnimationsEnabled(false) }
        } else {
            _store = StateObject(wrappedValue: MissionControlStore())
            _layout = StateObject(wrappedValue: LayoutCoordinator(defaults: .standard))
            _fleetManager = StateObject(wrappedValue: FleetManagerViewModel(snapshot: DemoFleetManager.snapshot()))
        }
    }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(layout)
                .environmentObject(fleetManager)
                .onAppear {
                    if !launch.isUITesting { AlenaPushBridge.shared.attach(store: store) }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        store.startPolling()
                        AlenaPushBridge.shared.refreshAuthorizationStatus()
                    } else if phase == .background {
                        store.stopPolling()
                    }
                }
        }
    }
}
