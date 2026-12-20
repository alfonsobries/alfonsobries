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

    /// A few free minutes inside a schedule, at the same time every day.
    struct Break: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        /// Minutes since midnight.
        var start: Int
        var length: Int

        func contains(minuteOfDay minute: Int) -> Bool {
            let offset = (minute - start + 24 * 60) % (24 * 60)
            return offset < length
        }
    }

    enum Manual: Codable, Equatable, Sendable {
        /// Blocked until the date, or until unblocked when there is none.
        case block(until: Date?)
        /// Free until the date, whatever the schedules say.
        case unblock(until: Date)
    }

    var rules: [Rule] = []
    var breaks: [Break] = []
    var manual: Manual?

    init(rules: [Rule] = [], breaks: [Break] = [], manual: Manual? = nil) {
        self.rules = rules
        self.breaks = breaks
        self.manual = manual
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        breaks = try container.decodeIfPresent([Break].self, forKey: .breaks) ?? []
        manual = try container.decodeIfPresent(Manual.self, forKey: .manual)
    }

    func isBlocked(at date: Date, calendar: Calendar = .current) -> Bool {
        switch manual {
        case .block(let until) where until.map({ date < $0 }) ?? true: return true
        case .unblock(let until) where date < until: return false
        default: return isScheduled(minute: Self.minuteOfWeek(date, calendar: calendar))
        }
    }

    /// What the schedules alone say for a minute of the week, without anything done by hand.
    func isScheduled(minute: Int) -> Bool {
        isRuleActive(minute: minute) && activeBreak(minute: minute) == nil
    }

    func activeBreak(minute: Int) -> Break? {
        breaks.first { $0.contains(minuteOfDay: minute % (24 * 60)) }
    }

    private func isRuleActive(minute: Int) -> Bool {
        rules.contains { rule in rule.isOn && rule.windows.contains { $0.contains(minute) || $0.contains(minute + Self.week) } }
    }

    /// The stretches of the week the schedules block, merged and with the breaks
    /// taken out, as minutes of the week; one that wraps ends past `week`.
    var blockedWindows: [ClosedRange<Int>] {
        var windows: [ClosedRange<Int>] = []
        var start: Int?
        for minute in 0 ... Self.week {
            let blocked = minute < Self.week && isScheduled(minute: minute)
            if blocked, start == nil { start = minute }
            if !blocked, let from = start {
                windows.append(from ... minute - 1)
                start = nil
            }
        }
        if windows.count > 1, let first = windows.first, let last = windows.last, first.lowerBound == 0, last.upperBound == Self.week - 1 {
            windows.removeFirst()
            windows[windows.count - 1] = last.lowerBound ... Self.week + first.upperBound
        }
        return windows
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
            if isScheduled(minute: Self.minuteOfWeek(probe, calendar: calendar)) != blocked { return probe }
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

/// A set of apps with its own schedules, breaks and blocks by hand.
nonisolated struct BlockGroup: Codable, Identifiable {
    var id = UUID()
    var name: String
    var selection = FamilyActivitySelection()
    var schedule = BlockSchedule()

    var hasApps: Bool {
        !(selection.applicationTokens.isEmpty && selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty)
    }

    /// Each group has its own shield, so one can be free while another is blocked.
    var store: ManagedSettingsStore { ManagedSettingsStore(named: .init("bloqueo-\(id.uuidString)")) }

    /// How many schedules the system watches for this group: one per blocked
    /// stretch, and one more for a block or unblock by hand.
    var monitors: Int { (schedule.rules.contains { $0.isOn } ? schedule.blockedWindows.count : 0) + 1 }
}

/// The groups of apps to block, kept in the keychain the app shares with its
/// extensions, and the shields the system puts over them.
nonisolated enum Blocking {
    struct Plan: Codable {
        var groups: [BlockGroup] = []

        init(groups: [BlockGroup] = []) { self.groups = groups }

        private enum CodingKeys: String, CodingKey { case groups, selection, schedule }

        /// A plan from before groups had one set of apps and one schedule.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let groups = try container.decodeIfPresent([BlockGroup].self, forKey: .groups) {
                self.groups = groups
            } else {
                let selection = try container.decodeIfPresent(FamilyActivitySelection.self, forKey: .selection) ?? FamilyActivitySelection()
                let schedule = try container.decodeIfPresent(BlockSchedule.self, forKey: .schedule) ?? BlockSchedule()
                groups = [BlockGroup(name: "Mis apps", selection: selection, schedule: schedule)]
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(groups, forKey: .groups)
        }

        /// The group whose apps include this one, for the shield.
        func group(for application: ApplicationToken?, category: ActivityCategoryToken? = nil, domain: WebDomainToken? = nil) -> BlockGroup? {
            groups.first { group in
                application.map(group.selection.applicationTokens.contains) == true
                    || category.map(group.selection.categoryTokens.contains) == true
                    || domain.map(group.selection.webDomainTokens.contains) == true
            }
        }
    }

    private static let vaultKey = "blocking-plan"
    /// The system watches at most 20 schedules per app; one stays for the
    /// end of the time the other parent gives.
    static let maximumSchedules = 19
    /// Where the plan before groups put its shield.
    private static var legacyStore: ManagedSettingsStore { ManagedSettingsStore(named: .init("bloqueo")) }

    static func load() -> Plan {
        Vault.get(vaultKey).flatMap { try? JSONDecoder().decode(Plan.self, from: Data($0.utf8)) } ?? Plan()
    }

    static func save(_ plan: Plan) {
        Vault.set((try? JSONEncoder().encode(plan)).map { String(decoding: $0, as: UTF8.self) }, for: vaultKey)
    }

    /// Puts up or takes down each group's shield for what the plan says at `date`.
    static func apply(_ plan: Plan = load(), at date: Date = .now) {
        legacyStore.clearAllSettings()
        for group in plan.groups { apply(group, at: date) }
    }

    /// Apps the other parent freed stay open in every group that covers them,
    /// over the schedules and over a block by hand.
    static func apply(_ group: BlockGroup, at date: Date = .now, asks: [Unlocks.Ask] = Unlocks.load()) {
        let selection = group.selection
        let store = group.store
        let free = Unlocks.free(at: date, in: asks)
        guard group.hasApps, group.schedule.isBlocked(at: date), !free.groups.contains(group.id) else {
            store.clearAllSettings()
            return
        }
        let cut = ShieldCut.cut(
            applications: selection.applicationTokens, categories: selection.categoryTokens, domains: selection.webDomainTokens,
            freeApplications: free.applications, freeDomains: free.domains
        )
        store.shield.applications = cut.applications.isEmpty ? nil : cut.applications
        store.shield.applicationCategories = cut.categories.isEmpty ? nil : .specific(cut.categories, except: cut.categoryExceptions)
        store.shield.webDomains = cut.domains.isEmpty ? nil : cut.domains
        store.shield.webDomainCategories = cut.categories.isEmpty ? nil : .specific(cut.categories, except: cut.domainCategoryExceptions)
    }

    private static var unlockActivity: DeviceActivityName { DeviceActivityName("unlocks") }

    /// Wakes the monitor when the next freed app has to block again.
    static func monitorUnlocks(now: Date = .now) {
        let center = DeviceActivityCenter()
        center.stopMonitoring([unlockActivity])
        guard let end = Unlocks.nextEnd(after: now) else { return }
        try? center.startMonitoring(unlockActivity, during: oneOff(from: now, until: end))
    }

    /// Asks the system to wake the monitor at every start and end, so the
    /// shields change with the app closed.
    static func monitor(_ plan: Plan, now: Date = .now) throws {
        let center = DeviceActivityCenter()
        center.stopMonitoring()
        for group in plan.groups {
            let prefix = String(group.id.uuidString.prefix(8))
            if group.schedule.rules.contains(where: \.isOn) {
                for (index, window) in group.schedule.blockedWindows.enumerated() {
                    let schedule = DeviceActivitySchedule(
                        intervalStart: components(window.lowerBound),
                        intervalEnd: components(window.upperBound + 1),
                        repeats: true
                    )
                    try center.startMonitoring(.init("g\(prefix)-\(index)"), during: schedule)
                }
            }
            if let until = group.schedule.change(after: now), group.schedule.manual != nil {
                try center.startMonitoring(.init("m\(prefix)"), during: oneOff(from: now, until: until))
            }
        }
        monitorUnlocks(now: now)
    }

    /// The system refuses intervals under 15 minutes; a shorter one ends later
    /// and wakes the monitor with the warning at the real end instead.
    static func oneOff(from now: Date, until: Date) -> DeviceActivitySchedule {
        let end = max(until, now.addingTimeInterval(16 * 60))
        let early = Int(end.timeIntervalSince(until))
        let calendar = Calendar.current
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(fields, from: now),
            intervalEnd: calendar.dateComponents(fields, from: end),
            repeats: false,
            warningTime: early > 0 ? DateComponents(second: early) : nil
        )
    }

    static func components(_ minuteOfWeek: Int) -> DateComponents {
        let minute = minuteOfWeek % BlockSchedule.week
        let day = minute / (24 * 60)
        // Back to the calendar's weekdays, where Sunday is 1.
        return DateComponents(hour: minute % (24 * 60) / 60, minute: minute % 60, weekday: (day + 1) % 7 + 1)
    }
}

/// While a group is blocked nothing on this phone may loosen it: only time
/// the other parent gives frees it before its schedule does.
nonisolated enum BlockLock {
    /// Whether the group's shield is up now, before anything the other parent gave.
    static func isLocked(_ group: BlockGroup, at now: Date) -> Bool {
        group.hasApps && group.schedule.isBlocked(at: now)
    }

    /// Why going from `old` to `new` isn't allowed, if it isn't.
    static func problem(from old: Blocking.Plan, to new: Blocking.Plan, at now: Date) -> String? {
        for before in old.groups where isLocked(before, at: now) {
            guard let after = new.groups.first(where: { $0.id == before.id }) else { return message }
            let selectionShrank = !before.selection.applicationTokens.isSubset(of: after.selection.applicationTokens)
                || !before.selection.categoryTokens.isSubset(of: after.selection.categoryTokens)
                || !before.selection.webDomainTokens.isSubset(of: after.selection.webDomainTokens)
            let scheduleChanged = before.schedule.rules != after.schedule.rules || before.schedule.breaks != after.schedule.breaks
            if selectionShrank || scheduleChanged || !isLocked(after, at: now) { return message }
            if case .block(let until) = after.schedule.manual, let until, case .block(let old?) = before.schedule.manual, until < old { return message }
        }
        return nil
    }

    static var message: String {
        "Mientras está bloqueado no se puede aflojar. Pídele tiempo a \(Unlocks.partnerName)."
    }
}

/// Groups and schedules sent in a link, so they don't have to be set up by
/// hand. Apps can't travel in a link: each group's are chosen on the phone.
nonisolated struct BlockingSetup: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        struct Rule: Codable, Equatable, Sendable {
            var name: String
            var days: [Int]
            var start: Int
            var end: Int
        }

        struct Break: Codable, Equatable, Sendable {
            var start: Int
            var length: Int
        }

        var name: String
        var rules: [Rule]
        var breaks: [Break]?
        /// Minutes it stays free from the moment the link is opened.
        var freeFor: Int?
    }

    var groups: [Group]

    /// `alfonsobries://bloqueo/configurar?datos=<base64url JSON>`
    init?(url: URL) {
        guard url.scheme == "alfonsobries", url.host() == "bloqueo", url.path() == "/configurar",
              var text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "datos" })?.value
        else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text), let setup = try? JSONDecoder().decode(Self.self, from: data), !setup.groups.isEmpty else { return nil }
        self = setup
    }

    /// The groups it describes. A group with the same name keeps the apps it had.
    func groups(replacing current: [BlockGroup], now: Date = .now) -> [BlockGroup] {
        groups.map { setup in
            var group = current.first { $0.name.localizedCaseInsensitiveCompare(setup.name) == .orderedSame } ?? BlockGroup(name: setup.name)
            group.name = setup.name
            group.schedule.rules = setup.rules.map {
                BlockSchedule.Rule(name: $0.name, kind: .daily, days: Set($0.days.filter { (0 ..< 7).contains($0) }), start: $0.start, end: $0.end)
            }
            group.schedule.breaks = (setup.breaks ?? []).map { BlockSchedule.Break(start: $0.start, length: $0.length) }
            group.schedule.manual = setup.freeFor.map { .unblock(until: now.addingTimeInterval(TimeInterval($0 * 60))) }
            return group
        }
    }
}

/// How a schedule reads, the same in the app and on the shield.
nonisolated enum BlockText {
    static let days = ["lun", "mar", "mié", "jue", "vie", "sáb", "dom"]
    static let fullDays = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]
    private static let locale = Locale(identifier: "es_MX")

    static func time(_ minutes: Int) -> String {
        time(Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: .now) ?? .now)
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).hour().minute())
    }

    static func describe(_ rule: BlockSchedule.Rule) -> String {
        switch rule.kind {
        case .daily:
            let days = rule.days.count == 7 ? "Todos los días" : rule.days.sorted().map { Self.days[$0] }.joined(separator: ", ")
            return "\(days.isEmpty ? "Ningún día" : days) · \(time(rule.start)) a \(time(rule.end))"
        case .range:
            return "\(Self.days[rule.startDay]) \(time(rule.start)) a \(Self.days[rule.endDay]) \(time(rule.end))"
        }
    }

    /// Today's times alone; other days with their name.
    static func when(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return time(date) }
        let day = (calendar.component(.weekday, from: date) + 5) % 7
        return "\(days[day]) \(time(date))"
    }

    /// Why the apps are blocked or free right now, and until when.
    static func reason(_ schedule: BlockSchedule, at now: Date) -> String {
        let end = schedule.change(after: now).map { when($0, now: now) }
        switch schedule.manual {
        case .block(let until) where until.map({ now < $0 }) ?? true:
            return end.map { "A mano, hasta \($0)" } ?? "A mano, hasta que lo quites"
        case .unblock(let until) where now < until:
            return "Libres hasta \(when(until, now: now))"
        default:
            if schedule.activeRule(at: now) != nil, schedule.activeBreak(minute: BlockSchedule.minuteOfWeek(now)) != nil {
                return end.map { "Descanso hasta \($0)" } ?? "Descanso"
            }
            if let rule = schedule.activeRule(at: now) {
                return end.map { "\(rule.name), hasta \($0)" } ?? rule.name
            }
            return end.map { "Siguiente bloqueo: \($0)" } ?? "Sin horarios prendidos"
        }
    }

    static func describe(_ pause: BlockSchedule.Break) -> String {
        "\(time(pause.start)), \(pause.length) min"
    }

    /// Why a schedule can't be saved, if it can't.
    static func problem(with rule: BlockSchedule.Rule) -> String? {
        if rule.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Ponle un nombre." }
        if rule.kind == .daily, rule.days.isEmpty { return "Elige al menos un día." }
        if rule.windows.isEmpty { return "Empieza y termina a la misma hora." }
        if rule.windows.contains(where: { $0.count < 15 }) { return "Tiene que durar al menos 15 minutos." }
        return nil
    }

    /// Why a plan can't be handed to the system, if it can't.
    static func problem(with plan: Blocking.Plan) -> String? {
        let total = plan.groups.reduce(0) { $0 + $1.monitors }
        if total > Blocking.maximumSchedules {
            return "Son demasiados horarios y descansos para el sistema (\(total) de \(Blocking.maximumSchedules)). Junta días, quita descansos o apaga algún horario."
        }
        return nil
    }
}
