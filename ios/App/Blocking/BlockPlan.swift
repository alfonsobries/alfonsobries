import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// When apps are blocked: weekly schedules, plus a block or unblock made by
/// hand that wins over them until it ends.
nonisolated struct BlockSchedule: Codable, Equatable, Sendable {
    /// Minutes since Monday 00:00, so a range can run from Friday night to Sunday.
    static let week = 7 * 24 * 60

    struct Rule: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case daily, range }

        var id = UUID()
        var name: String
        var isOn = true
        var kind: Kind
        /// Daily rules: the days (0 is Monday) and the minutes of the day it runs.
        /// When `end` is before `start` it runs past midnight.
        var days: Set<Int> = []
        var start = 22 * 60
        var end = 7 * 60
        /// Range rules: from a day and minute to another, every week.
        var startDay = 4
        var endDay = 6

        /// Each stretch it runs, as minutes of the week; one that wraps ends past `week`.
        var windows: [ClosedRange<Int>] {
            switch kind {
            case .daily:
                let length = (end - start + 24 * 60) % (24 * 60)
                return days.sorted().map { day in
                    let from = day * 24 * 60 + start
                    return from ... from + (length == 0 ? 24 * 60 : length) - 1
                }
            case .range:
                let from = startDay * 24 * 60 + start
                let to = endDay * 24 * 60 + end
                let length = (to - from + Self.week) % Self.week
                return length == 0 ? [] : [from ... from + length - 1]
            }
        }

        private static var week: Int { BlockSchedule.week }
    }

    enum Manual: Codable, Equatable, Sendable {
        /// Blocked until the date, or until unblocked when there is none.
        case block(until: Date?)
        /// Free until the date, whatever the schedules say.
        case unblock(until: Date)
    }

    var rules: [Rule] = []
    var manual: Manual?

    func isBlocked(at date: Date, calendar: Calendar = .current) -> Bool {
        switch manual {
        case .block(let until) where until.map({ date < $0 }) ?? true: return true
        case .unblock(let until) where date < until: return false
        default: return activeRule(at: date, calendar: calendar) != nil
        }
    }

    func activeRule(at date: Date, calendar: Calendar = .current) -> Rule? {
        let minute = Self.minuteOfWeek(date, calendar: calendar)
        return rules.first { rule in
            rule.isOn && rule.windows.contains { $0.contains(minute) || $0.contains(minute + Self.week) }
        }
    }

    /// When the block or the freedom in force now ends, if anything ends it.
    func change(after date: Date, calendar: Calendar = .current) -> Date? {
        if case .block(let until?) = manual, date < until { return until }
        if case .unblock(let until) = manual, date < until { return until }
        if case .block(nil) = manual { return nil }
        let blocked = isBlocked(at: date, calendar: calendar)
        var probe = calendar.date(bySetting: .second, value: 0, of: date) ?? date
        for _ in 0 ..< Self.week {
            probe = probe.addingTimeInterval(60)
            if (activeRule(at: probe, calendar: calendar) != nil) != blocked { return probe }
        }
        return nil
    }

    static func minuteOfWeek(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        // Calendar weekdays start on Sunday as 1.
        let day = ((parts.weekday ?? 2) + 5) % 7
        return day * 24 * 60 + (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// The apps to block and when, kept in the keychain the app shares with its
/// schedule monitor, and the shield the system puts over them.
nonisolated enum Blocking {
    struct Plan: Codable {
        var selection = FamilyActivitySelection()
        var schedule = BlockSchedule()
    }

    private static let vaultKey = "blocking-plan"
    /// Shared by the app and the monitor through its name.
    static var store: ManagedSettingsStore { ManagedSettingsStore(named: .init("bloqueo")) }

    static func load() -> Plan {
        Vault.get(vaultKey).flatMap { try? JSONDecoder().decode(Plan.self, from: Data($0.utf8)) } ?? Plan()
    }

    static func save(_ plan: Plan) {
        Vault.set((try? JSONEncoder().encode(plan)).map { String(decoding: $0, as: UTF8.self) }, for: vaultKey)
    }

    /// Puts up or takes down the shield for what the plan says at `date`.
    static func apply(_ plan: Plan = load(), at date: Date = .now) {
        let selection = plan.selection
        let store = store
        if plan.schedule.isBlocked(at: date) {
            store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
            store.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
            store.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
            store.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        } else {
            store.clearAllSettings()
        }
    }

    /// Asks the system to wake the monitor at every start and end, so the
    /// shield changes with the app closed.
    static func monitor(_ plan: Plan, now: Date = .now) throws {
        let center = DeviceActivityCenter()
        center.stopMonitoring()
        for rule in plan.schedule.rules where rule.isOn {
            for (index, window) in rule.windows.enumerated() {
                let schedule = DeviceActivitySchedule(
                    intervalStart: components(window.lowerBound),
                    intervalEnd: components(window.upperBound + 1),
                    repeats: true
                )
                try center.startMonitoring(.init("rule-\(rule.id.uuidString)-\(index)"), during: schedule)
            }
        }
        if let until = plan.schedule.change(after: now), plan.schedule.manual != nil, until.timeIntervalSince(now) >= 15 * 60 {
            let calendar = Calendar.current
            let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
            let schedule = DeviceActivitySchedule(
                intervalStart: calendar.dateComponents(fields, from: now),
                intervalEnd: calendar.dateComponents(fields, from: until),
                repeats: false
            )
            try center.startMonitoring(.init("manual"), during: schedule)
        }
    }

    private static func components(_ minuteOfWeek: Int) -> DateComponents {
        let minute = minuteOfWeek % BlockSchedule.week
        let day = minute / (24 * 60)
        // Back to the calendar's weekdays, where Sunday is 1.
        return DateComponents(hour: minute % (24 * 60) / 60, minute: minute % 60, weekday: (day + 1) % 7 + 1)
    }
}
