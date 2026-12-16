import CoreLocation
import Foundation
import OSLog
import UIKit

/// Tells the API whether this phone is at home. The system watches a circle
/// around the house and wakes the app when it crosses it, even if it was
/// closed, so this has to be running before any screen exists.
@Observable
final class PresenceMonitor: NSObject, CLLocationManagerDelegate {
    static let shared = PresenceMonitor()

    nonisolated enum Place: String, Codable, Sendable { case home, away }

    nonisolated struct Home: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        var radius: Double

        var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    }

    nonisolated struct Report: Codable, Equatable, Sendable {
        var place: Place
        var at: Date
        var delivered: Bool
    }

    private(set) var authorization: CLAuthorizationStatus
    private(set) var isPrecise: Bool
    private(set) var lastReport: Report?
    private(set) var home: Home?
    private(set) var problem: String?

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var api: API?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    /// There can only be one by this name, so it is opened once and kept.
    @ObservationIgnored private lazy var monitor = Task { await CLMonitor("presence") }
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var delivering: Report?
    @ObservationIgnored private var oneShot: CheckedContinuation<CLLocation, Error>?

    private static let log = Logger(subsystem: "com.alfonsobries.app", category: "presence")
    private static let region = "home"
    private static let homeKey = "presence.home"
    private static let reportKey = "presence.report"
    /// How long the server may go without hearing that nothing changed.
    private static let heartbeat: TimeInterval = 3600

    var isAlways: Bool { authorization == .authorizedAlways }
    var isWatching: Bool { isAlways && isPrecise && home != nil }

    private override init() {
        authorization = manager.authorizationStatus
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
        let defaults = UserDefaults.standard
        home = defaults.data(forKey: Self.homeKey).flatMap { try? JSONDecoder().decode(Home.self, from: $0) }
        lastReport = defaults.data(forKey: Self.reportKey).flatMap { try? JSONDecoder().decode(Report.self, from: $0) }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func start(api: API) {
        self.api = api
        watch()
        deliver()
        Task { await syncHome() }
    }

    func forget() {
        delivery?.cancel()
        delivering = nil
        api = nil
        home = nil
        watch()
        lastReport = nil
        UserDefaults.standard.removeObject(forKey: Self.homeKey)
        UserDefaults.standard.removeObject(forKey: Self.reportKey)
    }

    /// Where the house is comes from the API, so either phone can set it.
    func syncHome() async {
        guard let api, let automation: ClimateAutomation = try? await api.get("climate/automation") else { return }
        apply(automation.home)
    }

    func apply(_ fresh: Home?) {
        if fresh != home {
            home = fresh
            UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: Self.homeKey)
            watch()
        }
        check()
    }

    /// Asks again where the phone is. Crossings the system missed, such as
    /// while the phone was off, are caught here.
    func check() {
        guard let home, authorization == .authorizedAlways || authorization == .authorizedWhenInUse else { return }
        Task {
            guard let location = try? await locate() else { return }
            record(Self.place(of: location, home: home), from: "check")
        }
        deliver()
    }

    /// iOS only offers "always" after "while using", so this goes one step at
    /// a time, and to Settings once the system won't ask any more.
    func requestAccess() {
        switch authorization {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse where !UserDefaults.standard.bool(forKey: "presence.askedAlways"):
            UserDefaults.standard.set(true, forKey: "presence.askedAlways")
            manager.requestAlwaysAuthorization()
        default: UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
        }
    }

    func locate() async throws -> CLLocation {
        oneShot?.resume(throwing: CancellationError())
        return try await withCheckedThrowingContinuation {
            oneShot = $0
            manager.requestLocation()
        }
    }

    static func place(of location: CLLocation, home: Home) -> Place {
        let distance = location.distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude))
        // Someone the phone can't place for sure is treated as being home:
        // leaving the units on is cheaper than switching them off on a person.
        return distance - max(0, location.horizontalAccuracy) <= home.radius ? .home : .away
    }

    private func watch() {
        guard home != nil, isAlways else {
            manager.stopMonitoringSignificantLocationChanges()
            if watcher != nil { Task { await monitor.value.remove(Self.region) } }
            return
        }

        // A second signal for the crossings the zone misses. Both wake the app.
        manager.startMonitoringSignificantLocationChanges()

        if watcher == nil {
            watcher = Task {
                await drawZone()
                do {
                    for try await event in await monitor.value.events where event.identifier == Self.region {
                        if event.conditionUnsupported { Self.log.error("This device can't watch the zone") }
                        switch event.state {
                        case .satisfied: record(.home, from: "zone")
                        case .unsatisfied: record(.away, from: "zone")
                        default: break
                        }
                    }
                } catch {
                    problem = "El iPhone no pudo vigilar la zona de la casa. Reinícialo y abre la app otra vez."
                }
                watcher = nil
            }
        } else {
            Task { await drawZone() }
        }
    }

    private func drawZone() async {
        guard let home else { return }
        let monitor = await monitor.value
        let radius = max(home.radius, 100)
        // Drawing it again would drop the very crossing that woke the app.
        if let current = await monitor.record(for: Self.region)?.condition as? CLMonitor.CircularGeographicCondition,
           current.center.latitude == home.latitude, current.center.longitude == home.longitude, current.radius == radius { return }
        await monitor.remove(Self.region)
        await monitor.add(CLMonitor.CircularGeographicCondition(center: home.center, radius: radius), identifier: Self.region)
    }

    private func record(_ place: Place, from signal: String) {
        Self.log.notice("\(place.rawValue, privacy: .public) from \(signal, privacy: .public)")
        if let lastReport, lastReport.place == place, lastReport.delivered, lastReport.at.timeIntervalSinceNow > -Self.heartbeat { return }
        // A report still waiting keeps the time it really happened.
        if let lastReport, lastReport.place == place, !lastReport.delivered { return deliver() }
        keep(Report(place: place, at: .now, delivered: false))
        deliver()
    }

    private func keep(_ report: Report) {
        lastReport = report
        UserDefaults.standard.set(try? JSONEncoder().encode(report), forKey: Self.reportKey)
    }

    private func deliver() {
        guard let api, let report = lastReport, !report.delivered, delivering != report else { return }
        delivery?.cancel()
        delivering = report

        // Leaving drops the Wi-Fi, so a request can hang. Each one gets little
        // time, and whatever isn't delivered goes out with the next wake-up.
        var background = UIBackgroundTaskIdentifier.invalid
        let finish = {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask(withName: "presence") { [weak self] in
            self?.delivery?.cancel()
            finish()
        }
        delivery = Task {
            defer {
                if delivering == report { delivering = nil }
                finish()
            }
            for pause in [0, 1, 3] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                do {
                    try await api.perform("POST", "presence", ["state": .string(report.place.rawValue), "occurred_at": .string(report.at.iso)], timeout: 6)
                    if lastReport == report { keep(Report(place: report.place, at: report.at, delivered: true)) }
                    problem = nil
                    return
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    // MARK: CLLocationManagerDelegate, always called on the main thread.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            authorization = self.manager.authorizationStatus
            isPrecise = self.manager.accuracyAuthorization == .fullAccuracy
            watch()
            check()
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            oneShot?.resume(returning: location)
            oneShot = nil
            // The first one handed over after launching can be an old one.
            if let home, isAlways, location.timestamp.timeIntervalSinceNow > -120 { record(Self.place(of: location, home: home), from: "movement") }
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            oneShot?.resume(throwing: error)
            oneShot = nil
        }
    }
}
