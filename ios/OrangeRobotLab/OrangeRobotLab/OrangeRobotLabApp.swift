import SwiftUI
import UserNotifications
import BackgroundTasks

@main
struct OrangeRobotLabApp: App {
    @State private var lab = LabModel()
    @Environment(\.scenePhase) private var scenePhase
    private let notificationDelegate = LabNotificationDelegate()

    init() {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        BGTaskScheduler.shared.register(forTaskWithIdentifier: LabNotifications.refreshTaskID, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            let work = Task { @MainActor in
                let model = LabModel()            // loads the saved tests from disk
                await model.backgroundRefresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack { SplashView() }
                .environment(lab)
                .preferredColorScheme(.dark)
                .tint(Theme.orange)
                // Pick up any days of price history that finished since the app last looked.
                .task { await lab.syncHistory() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await lab.syncHistory() } }
        }
    }
}
