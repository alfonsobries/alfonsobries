import Foundation

/// Something done at a set time that pauses the devices until it is answered.
/// The gym is one; another only needs its own name and settings.
nonisolated struct Routine: Codable, Equatable, Sendable {
    /// 0 is Monday.
    var weekdays: Set<Int>
    /// Minutes of the day.
    var morning: Int
    var start: Int
    var length: Int
    /// Minutes before the start.
    var warnings: [Int]
    var phrases: [String]?
    /// What has to be typed to leave before time.
    var emergency: String?

    static let gym = Routine(weekdays: [0, 1, 2, 3], morning: 9 * 60, start: 12 * 60 + 50, length: 40, warnings: [20, 10])

    static func calendar() -> Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    static func key(_ date: Date, calendar: Calendar = calendar()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = calendar()) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    func applies(on date: Date, calendar: Calendar = calendar()) -> Bool {
        weekdays.contains((calendar.component(.weekday, from: date) + 5) % 7)
    }

    func start(on date: Date, _ day: RoutineDay?, calendar: Calendar = calendar()) -> Date {
        let minutes = day?.startMinutes ?? start
        // By the clock, so a day that changes its hour doesn't move it.
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date) ?? date
    }

    /// Hours today can still move to, leaving time for the first warning.
    func startOptions(after now: Date, calendar: Calendar = calendar()) -> [Int] {
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return stride(from: 11 * 60, through: 17 * 60, by: 30).filter { $0 - (warnings.max() ?? 0) > minute }
    }

    enum Phase: Equatable, Sendable {
        case idle
        case morning(at: Date)
        case warning(Int, at: Date)
        case locked(until: Date)
        /// Its time is over; everything stays covered until the answer.
        case checkIn

        var isCovering: Bool {
            switch self {
            case .locked, .checkIn: true
            case .idle, .morning, .warning: false
            }
        }
    }

    /// Computed from the clock and what is stored, so sleeping or relaunching
    /// never skips it.
    func phase(at now: Date, _ day: RoutineDay?, calendar: Calendar = calendar()) -> Phase {
        guard day?.outcome == nil else { return .idle }
        let start = start(on: now, day, calendar: calendar)
        let end = start.addingTimeInterval(TimeInterval(length * 60))

        if day?.startedAt != nil { return now < end ? .locked(until: end) : .checkIn }
        guard applies(on: now, calendar: calendar), now < end else { return .idle }
        if now >= start { return .locked(until: end) }
        if let warning = warnings.sorted().first(where: { now >= start.addingTimeInterval(TimeInterval(-$0 * 60)) }) {
            return .warning(warning, at: start)
        }
        let morning = calendar.date(bySettingHour: morning / 60, minute: morning % 60, second: 0, of: now) ?? now
        return now >= morning && day?.isSeen != true ? .morning(at: start) : .idle
    }
}

nonisolated struct RoutineDay: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, CaseIterable, Sendable {
        case exercise, rest, draw, lieDown, cancelled, emergency, done

        /// What can be answered when it ends.
        static let answers: [Outcome] = [.exercise, .rest, .draw, .lieDown]

        var label: String {
            switch self {
            case .exercise: "Ejercicio"
            case .rest: "Pausa"
            case .draw: "Dibujar"
            case .lieDown: "Recostarme"
            case .cancelled: "Cancelado"
            case .emergency: "Emergencia"
            case .done: "Listo"
            }
        }

        var icon: String {
            switch self {
            case .exercise: "figure.strengthtraining.traditional"
            case .rest: "cup.and.saucer"
            case .draw: "pencil.and.scribble"
            case .lieDown: "bed.double"
            case .cancelled: "xmark.circle"
            case .emergency: "exclamationmark.triangle"
            case .done: "checkmark"
            }
        }
    }

    var day: String
    /// That day's start, when it was moved.
    var startMinutes: Int?
    /// The morning notice was answered.
    var isSeen = false
    var startedAt: Date?
    var outcome: Outcome?
    var reason: String?
    var finishedAt: Date?
}

nonisolated struct RoutineStats: Equatable, Sendable {
    var streak = 0
    var week = 0
    var month = 0
    var total = 0

    init() {}

    /// Days without an answer (nothing was on) are skipped; any answer other
    /// than exercise ends the streak.
    init(_ days: [String: RoutineDay], now: Date, calendar: Calendar = Routine.calendar()) {
        let answered = days.values.filter { $0.outcome != nil && $0.day <= Routine.key(now, calendar: calendar) }.sorted { $0.day > $1.day }
        streak = answered.prefix { $0.outcome == .exercise }.count
        let dates = answered.filter { $0.outcome == .exercise }.compactMap { Routine.date($0.day, calendar: calendar) }
        total = dates.count
        week = dates.count { calendar.isDate($0, equalTo: now, toGranularity: .weekOfYear) }
        month = dates.count { calendar.isDate($0, equalTo: now, toGranularity: .month) }
    }

    var headline: String {
        switch streak {
        case 0: total == 0 ? "Aquí vas a ver tus días de ejercicio" : "\(total) \(total == 1 ? "día" : "días") de ejercicio en total"
        case 1: "1 día seguido de ejercicio"
        default: "\(streak) días seguidos de ejercicio"
        }
    }
}

/// How much of a text has been typed right. Capitals, curly quotes and extra
/// spaces don't count as mistakes; accents do.
nonisolated struct TypingMatch: Equatable, Sendable {
    let correct: Int
    let length: Int
    let hasError: Bool
    var isComplete: Bool { length > 0 && !hasError && correct == length }

    init(typed: String, target: String) {
        let target = Array(Self.normalize(target).trimmingCharacters(in: .whitespaces))
        var typed = Array(Self.normalize(typed))
        if typed.count == target.count + 1, typed.last == " " { typed.removeLast() }
        correct = zip(target, typed).prefix { $0 == $1 }.count
        length = target.count
        hasError = correct < typed.count
    }

    private static func normalize(_ text: String) -> String {
        let plain = text.replacing(/[\u{201C}\u{201D}]/, with: "\"").replacing(/[\u{2018}\u{2019}]/, with: "'").precomposedStringWithCanonicalMapping.lowercased()
        let words = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return plain.last?.isWhitespace == true && !words.isEmpty ? words + " " : words
    }
}
