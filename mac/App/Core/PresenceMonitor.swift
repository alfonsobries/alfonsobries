import Foundation

/// Only the phones say who is home; the Mac just reads what the API sends.
final class PresenceMonitor {
    static let shared = PresenceMonitor()

    nonisolated enum Place: String, Codable, Sendable { case home, away }

    nonisolated struct Home: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        var radius: Double
    }

    func apply(_: Home?) {}
}
