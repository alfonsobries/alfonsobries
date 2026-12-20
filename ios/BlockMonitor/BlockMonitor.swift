import DeviceActivity
import Foundation

/// Woken by the system when a schedule starts or ends, with the app closed.
/// It looks a little ahead, since the call can come a moment early.
final class BlockMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        Blocking.apply(at: .now.addingTimeInterval(90))
    }

    /// A block or unblock by hand shorter than 15 minutes ends here.
    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        super.intervalWillEndWarning(for: activity)
        // Time someone gave ends exactly here, not a little later.
        let unlocks = activity.rawValue == "unlocks"
        Blocking.apply(at: .now.addingTimeInterval(unlocks ? 5 : 90))
        if unlocks { Blocking.monitorUnlocks(now: .now.addingTimeInterval(5)) }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        Blocking.apply(at: .now.addingTimeInterval(90))
        if activity.rawValue == "unlocks" { Blocking.monitorUnlocks() }
    }
}
