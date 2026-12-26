import CoreSpotlight
import SwiftUI
import UserNotifications

@main
struct AlfonsoApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Session.shared)
                .environment(Router.shared)
                .environment(Machine.shared)
                .environment(\.locale, Format.locale)
                .tint(Color(.label))
                .onOpenURL { Router.shared.open($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { Router.shared.open(url) }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let url = Spotlight.link(in: activity) { Router.shared.open(url) }
                }
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active:
                Session.shared.realtime?.start()
                Task { await BlockingStore.refreshUnlocks() }
                Task { await GymPhone.shared.refresh() }
                PresenceMonitor.shared.check()
                Task { await PresenceMonitor.shared.syncHome() }
            case .background:
                Session.shared.realtime?.stop()
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = Push.shared
        // Every notice comes from the API. Whatever the phone still has scheduled
        // was left by an earlier app with this identifier, and repeats forever.
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        // Crossing the house's limits can launch the app with no screen, so
        // the session and the location manager start here and not in a view.
        Session.shared.restore()
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Push.shared.store(deviceToken)
    }

    /// An answer to a request for time, or to the gym on another device, frees
    /// the apps without opening this one.
    func application(_: UIApplication, didReceiveRemoteNotification _: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        async let gym = GymPhone.shared.refresh()
        let unlocks = await BlockingStore.refreshUnlocks()
        return await gym || unlocks ? .newData : .noData
    }
}
