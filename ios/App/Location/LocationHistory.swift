import CoreLocation
import CryptoKit
import Foundation
import OSLog
import UIKit

/// Keeps where this phone has been: the places it stopped (visits) and points
/// on the way, from the system's low-power signals. It is off until the person
/// turns it on, needs location "always", and wakes the app even when closed.
/// Points wait in a file only readable once the phone has been unlocked, and
/// go to the API, which stores the coordinates encrypted and never hands
/// them back.
@Observable
final class LocationHistory: NSObject, CLLocationManagerDelegate {
    static let shared = LocationHistory()

    nonisolated struct Point: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case visit, move }

        let id: UUID
        let kind: Kind
        let recordedAt: Date
        var endedAt: Date?
        let latitude: Double
        let longitude: Double
        let accuracy: Double

        var json: JSON {
            [
                "id": .string(id.uuidString.lowercased()),
                "kind": .string(kind.rawValue),
                "recorded_at": .string(recordedAt.iso),
                "ended_at": endedAt.map { .string($0.iso) } ?? .null,
                "latitude": .double(latitude),
                "longitude": .double(longitude),
                "accuracy": .double(accuracy),
            ]
        }
    }

    private(set) var isOn: Bool
    private(set) var authorization: CLAuthorizationStatus
    private(set) var isPrecise: Bool
    private(set) var pending: [Point] = []
    private(set) var problem: String?

    var isRecording: Bool { isOn && authorization == .authorizedAlways }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var api: API?
    @ObservationIgnored private var sending: Task<Void, Never>?

    private nonisolated static let log = Logger(subsystem: "com.alfonsobries.app", category: "history")
    private static let onKey = "history.on"
    private static let batch = 200
    /// Points closer than this to the last one add nothing to the path.
    private static let minimumStep: CLLocationDistance = 150

    private static var queueFile: URL {
        URL.applicationSupportDirectory.appending(path: "location-history.json")
    }

    private override init() {
        isOn = UserDefaults.standard.bool(forKey: Self.onKey)
        authorization = manager.authorizationStatus
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
        super.init()
        pending = Self.readQueue()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = true
    }

    func start(api: API) {
        self.api = api
        watch()
        send()
    }

    /// Signing out: stops recording and drops what this phone still had queued.
    func forget() {
        sending?.cancel()
        api = nil
        setOn(false)
        pending = []
        try? FileManager.default.removeItem(at: Self.queueFile)
    }

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.onKey)
        if on, authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        else if on, authorization == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
        watch()
    }

    func deleteAll() async throws {
        guard let api else { throw URLError(.userAuthenticationRequired) }
        try await api.perform("DELETE", "location-points")
        pending = []
        writeQueue()
    }

    private func watch() {
        if isRecording {
            manager.startMonitoringVisits()
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringVisits()
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    private func add(_ point: Point) {
        if let index = pending.firstIndex(where: { $0.id == point.id }) {
            pending[index] = point
        } else {
            if point.kind == .move, let last = pending.last(where: { $0.kind == .move }),
               CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude)) < Self.minimumStep {
                return
            }
            pending.append(point)
        }
        writeQueue()
        send()
    }

    /// Sends what is waiting. A wake-up in the background lasts seconds, so it
    /// asks the system for a little time and keeps what didn't go for the next one.
    private func send() {
        guard let api, !pending.isEmpty, sending == nil else { return }
        var background = UIBackgroundTaskIdentifier.invalid
        let finish = {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        background = UIApplication.shared.beginBackgroundTask(withName: "history") { [weak self] in
            self?.sending?.cancel()
            finish()
        }
        sending = Task {
            defer {
                sending = nil
                finish()
            }
            while !pending.isEmpty, !Task.isCancelled {
                let chunk = Array(pending.prefix(Self.batch))
                do {
                    try await api.perform("POST", "location-points", ["points": .array(chunk.map(\.json))], timeout: 15)
                } catch {
                    Self.log.error("Could not send \(chunk.count) points: \(error.localizedDescription, privacy: .public)")
                    problem = "Hay \(pending.count) lugares esperando conexión para guardarse."
                    return
                }
                // A visit can get its end while it was being sent; that one stays.
                pending.removeAll { sent in chunk.contains { $0 == sent } }
                writeQueue()
            }
            problem = nil
        }
    }

    // MARK: Queue on disk

    private static func readQueue() -> [Point] {
        guard let data = try? Data(contentsOf: queueFile) else { return [] }
        return (try? JSONDecoder.history.decode([Point].self, from: data)) ?? []
    }

    private func writeQueue() {
        let url = Self.queueFile
        do {
            if pending.isEmpty { try? FileManager.default.removeItem(at: url); return }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Background wake-ups can come while the phone is locked, after it
            // was first unlocked; before that the file can't be read at all.
            try JSONEncoder.history.encode(pending).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var excluded = url
            try excluded.setResourceValues(values)
        } catch {
            Self.log.error("Could not keep the queue: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The same visit arrives twice, first open and then with its end, so its
    /// id comes from where and when it began.
    nonisolated static func visitID(arrival: Date, coordinate: CLLocationCoordinate2D) -> UUID {
        let key = "visit:\(Int(arrival.timeIntervalSince1970)):\(String(format: "%.4f,%.4f", coordinate.latitude, coordinate.longitude))"
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    // MARK: CLLocationManagerDelegate, always called on the main thread.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            authorization = self.manager.authorizationStatus
            isPrecise = self.manager.accuracyAuthorization == .fullAccuracy
            if isOn, authorization == .authorizedWhenInUse, !UserDefaults.standard.bool(forKey: "history.askedAlways") {
                UserDefaults.standard.set(true, forKey: "history.askedAlways")
                self.manager.requestAlwaysAuthorization()
            }
            watch()
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didVisit visit: CLVisit) {
        let arrival = visit.arrivalDate, departure = visit.departureDate
        let coordinate = visit.coordinate, accuracy = visit.horizontalAccuracy
        MainActor.assumeIsolated {
            guard isRecording, arrival != .distantPast else { return }
            add(Point(
                id: Self.visitID(arrival: arrival, coordinate: coordinate),
                kind: .visit,
                recordedAt: arrival,
                endedAt: departure == .distantFuture ? nil : departure,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                accuracy: accuracy
            ))
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard isRecording else { return }
            for location in locations where location.horizontalAccuracy >= 0 && location.horizontalAccuracy < 1000 {
                add(Point(id: UUID(), kind: .move, recordedAt: location.timestamp, endedAt: nil, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy))
            }
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        Self.log.error("\(error.localizedDescription, privacy: .public)")
    }
}

private extension JSONEncoder {
    static var history: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var history: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
