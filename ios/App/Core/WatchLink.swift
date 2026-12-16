import Foundation
import WatchConnectivity

/// Hands the session to the watch, which then controls the air conditioners
/// without the phone.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    private nonisolated(unsafe) var pending: [String: Any]?

    func push(token: String) {
        guard WCSession.isSupported() else { return }
        pending = [
            "token": token,
            "climateUrl": Config.apiURL.appending(path: "climate").absoluteString,
            "climateUnitUrl": Config.apiURL.appending(path: "climate/units/9999999999").absoluteString,
        ]
        let session = WCSession.default
        session.delegate = self
        session.activationState == .activated ? flush() : session.activate()
    }

    private nonisolated func flush() {
        guard let pending, WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(pending)
    }

    nonisolated func session(_: WCSession, activationDidCompleteWith _: WCSessionActivationState, error _: Error?) { flush() }
    nonisolated func sessionDidBecomeInactive(_: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_: WCSession) { flush() }
}
