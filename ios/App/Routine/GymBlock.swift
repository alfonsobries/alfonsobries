import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// The apps the gym pauses on this phone, from its start until it is
/// answered. Kept where the extensions can read it with the app closed.
nonisolated enum GymBlock {
    struct State: Codable {
        var selection = FamilyActivitySelection()
        var routine = Routine.gym
        var day: RoutineDay?

        var hasApps: Bool { !(selection.applicationTokens.isEmpty && selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty) }

        /// Of the schedules the system lets the app watch: every day's start,
        /// and today's when it was moved.
        var monitors: Int { hasApps ? 2 : 0 }

        func today(at now: Date) -> RoutineDay? { day?.day == Routine.key(now) ? day : nil }
        func isCovering(at now: Date) -> Bool { hasApps && routine.phase(at: now, today(at: now)).isCovering }
    }

    private static let key = "gym-block"
    private static var shield: ManagedSettingsStore { ManagedSettingsStore(named: .init("gimnasio")) }

    static func load() -> State {
        Vault.get(key).flatMap { try? JSONDecoder().decode(State.self, from: Data($0.utf8)) } ?? State()
    }

    static func save(_ state: State) {
        Vault.set((try? JSONEncoder().encode(state)).map { String(decoding: $0, as: UTF8.self) }, for: key)
    }

    static func apply(at now: Date = .now) {
        var state = load()
        guard state.isCovering(at: now) else { return shield.clearAllSettings() }
        // Once started it stays until the answer, even after its time ends.
        if state.today(at: now)?.startedAt == nil {
            var day = state.today(at: now) ?? RoutineDay(day: Routine.key(now))
            day.startedAt = now
            state.day = day
            save(state)
        }
        let selection = state.selection
        shield.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        shield.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        shield.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        shield.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }

    /// Wakes the monitor at the start of each day's, and before midnight to
    /// leave the next day clean.
    static func monitor(now: Date = .now) throws {
        let center = DeviceActivityCenter()
        let daily = DeviceActivityName("gym"), moved = DeviceActivityName("gym-today")
        center.stopMonitoring([daily, moved])
        let state = load()
        guard state.hasApps else { return }
        let start = min(state.routine.start, 23 * 60)
        try center.startMonitoring(daily, during: DeviceActivitySchedule(
            intervalStart: DateComponents(hour: start / 60, minute: start % 60), intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true
        ))
        if let day = state.today(at: now), day.startMinutes != nil, day.outcome == nil {
            let start = state.routine.start(on: now, day)
            if start > now { try center.startMonitoring(moved, during: Blocking.oneOff(from: now, until: start)) }
        }
    }
}
