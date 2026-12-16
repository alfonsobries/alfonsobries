import CoreLocation
import Foundation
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
    @ObservationIgnored private var oneShot: CheckedContinuation<CLLocation, Error>?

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
        manager.monitoredRegions.forEach(manager.stopMonitoring)
        delivery?.cancel()
        api = nil
        home = nil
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
        if isAlways, let region = manager.monitoredRegions.first(where: { $0.identifier == Self.region }) {
            manager.requestState(for: region)
        } else {
            Task {
                guard let location = try? await locate() else { return }
                record(Self.place(of: location, home: home))
            }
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
        manager.monitoredRegions.filter { $0.identifier == Self.region }.forEach(manager.stopMonitoring)
        guard let home, isAlways, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let region = CLCircularRegion(center: home.center, radius: max(home.radius, 100), identifier: Self.region)
        region.notifyOnEntry = true
        region.notifyOnExit = true
        manager.startMonitoring(for: region)
    }

    private func record(_ place: Place) {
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
        guard let api, let report = lastReport, !report.delivered else { return }
        delivery?.cancel()

        let background = UIApplication.shared.beginBackgroundTask(withName: "presence")
        delivery = Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            for pause in [0, 2, 5, 10] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                do {
                    try await api.perform("POST", "presence", ["state": .string(report.place.rawValue), "occurred_at": .string(report.at.iso)])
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

    nonisolated func locationManager(_: CLLocationManager, didStartMonitoringFor _: CLRegion) {
        MainActor.assumeIsolated { manager.monitoredRegions.forEach(manager.requestState) }
    }

    nonisolated func locationManager(_: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard region.identifier == "home" else { return }
        MainActor.assumeIsolated {
            switch state {
            case .inside: record(.home)
            case .outside: record(.away)
            case .unknown: break
            }
        }
    }

    nonisolated func locationManager(_: CLLocationManager, monitoringDidFailFor _: CLRegion?, withError _: Error) {
        MainActor.assumeIsolated { problem = "El iPhone no pudo vigilar la zona de la casa. Reinícialo y abre la app otra vez." }
    }

    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            oneShot?.resume(returning: location)
            oneShot = nil
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            oneShot?.resume(throwing: error)
            oneShot = nil
        }
    }
}
