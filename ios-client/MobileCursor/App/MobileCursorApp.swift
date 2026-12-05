import SwiftUI
import BackgroundTasks

@main
struct MobileCursorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .preferredColorScheme(appState.colorSchemeOverride)
                .dismissKeyboardOnTap()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.mobilecursor.app.refresh", using: nil) { task in
            Self.handleAppRefresh(task: task as! BGAppRefreshTask)
        }
        // Bulletproof keyboard dismiss on any empty-area tap (UIKit window gesture).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Keyboard.installTapToDismiss()
        }
        // Agent work lives on the VPS — closing the app must not stop runs.
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        Keyboard.installTapToDismiss()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        scheduleAppRefresh()
        // Keep a short background task to flush WS & update Live Activity
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = application.beginBackgroundTask {
            application.endBackgroundTask(bgTask)
        }
        Task {
            await AppState.shared.websocket.reconnectIfNeeded()
            await AgentLiveActivityManager.shared.refreshFromServer()
            application.endBackgroundTask(bgTask)
        }
    }

    private func scheduleAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: "com.mobilecursor.app.refresh")
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handleAppRefresh(task: BGAppRefreshTask) {
        task.expirationHandler = { task.setTaskCompleted(success: false) }
        Task {
            await AppState.shared.websocket.reconnectIfNeeded()
            await AgentLiveActivityManager.shared.refreshFromServer()
            task.setTaskCompleted(success: true)
        }
    }
}
