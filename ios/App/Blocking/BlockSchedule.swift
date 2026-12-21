import Foundation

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

        /// A daily rule that ends when it starts runs around the clock.
        var isAllDay: Bool { kind == .daily && start == end }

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
            return "\(days.isEmpty ? "Ningún día" : days) · \(rule.isAllDay ? "todo el día" : "\(time(rule.start)) a \(time(rule.end))")"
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
                return end.map { "\(rule.name), hasta \($0)" } ?? "Todo el día"
            }
            return end.map { "Siguiente bloqueo: \($0)" } ?? "Sin horarios prendidos"
        }
    }

    /// "15 minutos", "2 horas".
    static func duration(_ minutes: Int) -> String {
        guard minutes >= 60, minutes % 60 == 0 else { return minutes == 1 ? "1 minuto" : "\(minutes) minutos" }
        return minutes == 60 ? "1 hora" : "\(minutes / 60) horas"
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
}
