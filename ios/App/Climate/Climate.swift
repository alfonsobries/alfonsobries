import Foundation
import SwiftUI
import WidgetKit

nonisolated struct ClimateUnit: Codable, Identifiable, Equatable, Sendable {
    struct State: Codable, Equatable, Sendable {
        var power: Bool
        var targetTemperature: Double
        var mode: String
        var fanSpeed: String
        var swing: String
        var eco: Bool
        var turbo: Bool
        var sleep: Bool
        var indoorTemperature: Double?
        var outdoorTemperature: Double?
    }

    struct Capabilities: Codable, Equatable, Sendable {
        var modes: [String]
        var fanSpeeds: [String]
        var swings: [String]
        var minTemperature: Double
        var maxTemperature: Double
        var halfDegrees: Bool
        var eco: Bool
        var turbo: Bool

        var step: Double { halfDegrees ? 0.5 : 1 }
        func clamp(_ value: Double) -> Double { min(maxTemperature, max(minTemperature, (value / step).rounded() * step)) }
    }

    let id: String
    let name: String
    var online: Bool
    var state: State?
    let capabilities: Capabilities

    var isOn: Bool { state?.power ?? false }
}

nonisolated struct ClimateAutomation: Codable, Equatable, Sendable {
    struct Member: Codable, Equatable, Sendable, Identifiable {
        let member: String
        let name: String
        let presence: PresenceMonitor.Place?
        let changedAt: Date?
        let reportedAt: Date?
        var id: String { member }
        var firstName: String { Person.Member(rawValue: member)?.name ?? name }
    }

    var enabled: Bool
    var home: PresenceMonitor.Home?
    let switchedOff: [String]
    let people: [Member]
}

/// The house's air conditioners. A change shows at once and goes out when the
/// person stops adjusting; if the unit refuses, it goes back.
@Observable
final class ClimateStore {
    private nonisolated struct Overview: Codable, Sendable {
        let configured: Bool
        let units: [ClimateUnit]
        let automation: ClimateAutomation
    }

    private(set) var units: [ClimateUnit] = []
    private(set) var automation: ClimateAutomation?
    private(set) var isConfigured = true
    private(set) var isLoading = false
    private(set) var isStale = false
    private(set) var failure: String?
    var problem: String?

    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var pending: [String: [String: JSON]] = [:]
    @ObservationIgnored private var confirmed: [String: ClimateUnit] = [:]
    @ObservationIgnored private var senders: [String: Task<Void, Never>] = [:]

    init(api: API, cache: DiskCache) {
        self.api = api
        self.cache = cache
        if let saved = cache.read(Overview.self, "climate") {
            units = saved.units
            automation = saved.automation
            isStale = true
        }
    }

    var onCount: Int { units.count(where: \.isOn) }
    var outdoor: Double? { units.compactMap { $0.state?.outdoorTemperature }.first }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let overview: Overview = try await api.get("climate")
            isConfigured = overview.configured
            // A unit being adjusted keeps what the finger says.
            let before = units.map(\.isOn)
            units = overview.units.map { unit in senders[unit.id] == nil ? unit : self.unit(unit.id) ?? unit }
            if units.map(\.isOn) != before { WidgetCenter.shared.reloadTimelines(ofKind: "climate") }
            keep(overview.automation)
            cache.write(overview, "climate")
            isStale = false
            failure = nil
        } catch is CancellationError {
        } catch {
            isStale = true
            failure = error.localizedDescription
        }
    }

    func unit(_ id: String) -> ClimateUnit? { units.first { $0.id == id } }

    func change(_ id: String, _ change: [String: JSON], apply: (inout ClimateUnit.State) -> Void) {
        guard let index = units.firstIndex(where: { $0.id == id }), units[index].state != nil else { return }
        if senders[id] == nil { confirmed[id] = units[index] }
        apply(&units[index].state!)
        pending[id, default: [:]].merge(change) { $1 }

        // Only the wait is cancelled: a request already out has to come back.
        let isSwitch = change["power"] != nil
        waits[id]?.cancel()
        waits[id] = Task {
            try? await Task.sleep(for: .milliseconds(isSwitch ? 80 : 650))
            guard !Task.isCancelled else { return }
            await flush(id)
        }
        if senders[id] == nil { senders[id] = Task {} }
    }

    @ObservationIgnored private var waits: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var sending: Set<String> = []

    private func flush(_ id: String) async {
        guard !sending.contains(id) else { return }
        sending.insert(id)
        defer { sending.remove(id) }

        while let body = pending.removeValue(forKey: id) {
            do {
                let fresh: ClimateUnit = try await api.send("PATCH", "climate/units/\(id)", body)
                confirmed[id] = fresh
                if pending[id] == nil {
                    replace(fresh)
                    WidgetCenter.shared.reloadTimelines(ofKind: "climate")
                }
            } catch {
                pending[id] = nil
                if let previous = confirmed[id] { replace(previous) }
                problem = error.localizedDescription
            }
        }
        senders[id] = nil
    }

    private func replace(_ unit: ClimateUnit) {
        if let index = units.firstIndex(where: { $0.id == unit.id }) { units[index] = unit }
    }

    func setPower(_ unit: ClimateUnit, _ on: Bool) { change(unit.id, ["power": .bool(on)]) { $0.power = on } }
    func turnAllOff() { units.filter(\.isOn).forEach { setPower($0, false) } }

    func setAutomation(enabled: Bool) async {
        let previous = automation
        automation?.enabled = enabled
        await configure(["enabled": .bool(enabled)], orRestore: previous)
    }

    func setHome(_ home: PresenceMonitor.Home) async {
        let previous = automation
        automation?.home = home
        await configure(["home": ["latitude": .double(home.latitude), "longitude": .double(home.longitude), "radius": .int(Int(home.radius))]], orRestore: previous)
    }

    private func configure(_ body: [String: JSON], orRestore previous: ClimateAutomation?) async {
        do {
            keep(try await api.send("PATCH", "climate/automation", body))
        } catch {
            automation = previous
            problem = error.localizedDescription
        }
    }

    func refreshAutomation() async {
        if let fresh: ClimateAutomation = try? await api.get("climate/automation") { keep(fresh) }
    }

    private func keep(_ fresh: ClimateAutomation) {
        automation = fresh
        PresenceMonitor.shared.apply(fresh.home)
    }
}

nonisolated enum ClimateLabel {
    static func color(_ mode: String) -> Color {
        switch mode {
        case "heat": .orange
        case "dry": .teal
        case "fan": .mint
        case "auto": .indigo
        default: .blue
        }
    }

    static func mode(_ key: String) -> (name: String, icon: String) {
        switch key {
        case "cool": ("Frío", "snowflake")
        case "heat": ("Calor", "sun.max.fill")
        case "dry": ("Seco", "drop.fill")
        case "fan": ("Ventilar", "fan.fill")
        default: ("Auto", "wand.and.sparkles")
        }
    }

    static func fan(_ key: String) -> String {
        switch key {
        case "silent": "Silencioso"
        case "low": "Baja"
        case "medium": "Media"
        case "high": "Alta"
        case "max": "Máxima"
        default: "Automática"
        }
    }

    static func swing(_ key: String) -> String {
        switch key {
        case "horizontal": "De lado a lado"
        case "vertical": "De arriba a abajo"
        case "both": "Todo"
        default: "Fijo"
        }
    }
}
