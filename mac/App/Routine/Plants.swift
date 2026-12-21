import Foundation

nonisolated struct Plant: Codable, Equatable, Sendable {
    var name: String
    /// 0 is Monday.
    var weekdays: Set<Int>
    /// Millilitres.
    var amount: Int
    var note: String?
    /// The day it was added: nothing before it counts as missed.
    var since: String

    var amountText: String {
        amount >= 1000 ? "\((Double(amount) / 1000).formatted(.number.precision(.fractionLength(0 ... 2)).locale(Locale(identifier: "es_MX")))) \(amount == 1000 ? "litro" : "litros")" : "\(amount) ml"
    }
}

/// When each plant needs water, and what the Mac does about it.
nonisolated struct Plants: Codable, Equatable, Sendable {
    var plants: [Plant] = []
    /// Minutes of the day it can start between.
    var start = 10 * 60
    var end = 18 * 60
    /// Minutes the screens stay covered.
    var length = 3

    static let notice = 5
    static let delays = [5, 15, 60]

    enum Phase: Equatable, Sendable {
        case idle
        /// Something needs water and nobody has been told yet.
        case announce
        case soon(at: Date)
        case locked(until: Date)
        /// The time is over; it opens by saying it is done.
        case checkIn

        var isCovering: Bool {
            switch self {
            case .locked, .checkIn: true
            case .idle, .announce, .soon: false
            }
        }
    }

    /// What needs water: its last day passed without anybody watering since.
    func due(at now: Date, _ days: [String: RoutineDay], calendar: Calendar = Routine.calendar()) -> [Plant] {
        let today = Routine.key(now, calendar: calendar)
        let last = days.values.filter { $0.outcome == .done && $0.day <= today }.map(\.day).max() ?? ""
        return plants.filter { plant in
            (0 ..< 7).contains { back in
                guard let date = calendar.date(byAdding: .day, value: -back, to: now) else { return false }
                let key = Routine.key(date, calendar: calendar)
                return key > last && key >= plant.since && plant.weekdays.contains((calendar.component(.weekday, from: date) + 5) % 7)
            }
        }
    }

    func phase(at now: Date, _ days: [String: RoutineDay], calendar: Calendar = Routine.calendar()) -> Phase {
        let day = days[Routine.key(now, calendar: calendar)]
        guard day?.outcome == nil, !due(at: now, days, calendar: calendar).isEmpty else { return .idle }
        if let started = day?.startedAt {
            let until = started.addingTimeInterval(TimeInterval(length * 60))
            return now < until ? .locked(until: until) : .checkIn
        }
        if let minutes = day?.startMinutes, let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now) {
            if now < at { return .soon(at: at) }
            // Much later than that, the Mac was asleep and it is told again.
            if now < at.addingTimeInterval(90) { return .locked(until: at.addingTimeInterval(TimeInterval(length * 60))) }
        }
        let minute = Self.minute(now, calendar)
        return minute >= start - Self.notice && minute < end ? .announce : .idle
    }

    /// The minute it covers when it is told now: the set one, or in five minutes.
    func coverMinute(from now: Date, calendar: Calendar = Routine.calendar()) -> Int {
        max(start, Self.minute(now.addingTimeInterval(59), calendar) + Self.notice)
    }

    private static func minute(_ date: Date, _ calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}

typealias PlantStore = RoutineStore<Plants>

extension RoutineStore where Settings == Plants {
    func phase(at now: Date) -> Plants.Phase { routine.phase(at: now, days) }
    func due(at now: Date) -> [Plant] { routine.due(at: now, days) }
    /// It can be put off once; the day keeps by how much.
    func canDelay(_ now: Date) -> Bool { today(now)?.reason == nil }

    func delay(_ minutes: Int, now: Date = .now) {
        guard canDelay(now), let start = today(now)?.startMinutes, Plants.delays.contains(minutes) else { return }
        change(now) {
            $0.startMinutes = min(start + minutes, 24 * 60 - 1)
            $0.reason = "\(minutes)"
        }
    }
}
