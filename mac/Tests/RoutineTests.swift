import Foundation
import Testing
@testable import AlfonsoMac

struct RoutineTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// 2026-12-21 is a Monday.
    private func at(_ hour: Int, _ minute: Int, day: Int = 21) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func phase(_ now: Date, _ day: RoutineDay? = nil) -> Routine.Phase { Routine.gym.phase(at: now, day, calendar: calendar) }

    @Test func goesThroughTheDay() {
        #expect(phase(at(8, 59)) == .idle)
        #expect(phase(at(9, 0)) == .morning(at: at(12, 50)))
        #expect(phase(at(12, 30)) == .warning(20, at: at(12, 50)))
        #expect(phase(at(12, 40)) == .warning(10, at: at(12, 50)))
        #expect(phase(at(12, 50)) == .locked(until: at(13, 30)))
        #expect(phase(at(13, 30)) == .idle)
        #expect(phase(at(12, 55, day: 25)) == .idle)
    }

    @Test func staysUntilItIsAnswered() {
        var day = RoutineDay(day: "2026-12-21", isSeen: true, startedAt: at(12, 50))
        #expect(phase(at(13, 0), day) == .locked(until: at(13, 30)))
        #expect(phase(at(18, 0), day) == .checkIn)
        day.outcome = .exercise
        #expect(phase(at(13, 0), day) == .idle)
    }

    @Test func movesWithItsWarnings() {
        let day = RoutineDay(day: "2026-12-21", startMinutes: 15 * 60, isSeen: true)
        #expect(phase(at(12, 50), day) == .idle)
        #expect(phase(at(14, 40), day) == .warning(20, at: at(15, 0)))
        #expect(phase(at(15, 0), day) == .locked(until: at(15, 40)))
        #expect(Routine.gym.startOptions(after: at(16, 0), calendar: calendar) == [16 * 60 + 30, 17 * 60])
    }

    @Test func countsTheStreak() {
        func day(_ number: Int, _ outcome: RoutineDay.Outcome?) -> (String, RoutineDay) {
            let key = "2026-12-\(number)"
            return (key, RoutineDay(day: key, outcome: outcome))
        }
        let days = Dictionary(uniqueKeysWithValues: [day(14, .exercise), day(15, .cancelled), day(16, .exercise), day(17, .exercise), day(21, nil)])
        let stats = RoutineStats(days, now: at(10, 0), calendar: calendar)
        #expect(stats.streak == 2)
        #expect(stats.week == 0)
        #expect(stats.month == 3)
    }

    @Test func typingForgivesCapitalsButNotAccents() {
        #expect(TypingMatch(typed: "estoy  SEGURO ", target: "Estoy seguro").isComplete)
        #expect(TypingMatch(typed: "Estoy ", target: "Estoy seguro").hasError == false)
        #expect(TypingMatch(typed: "dia", target: "día").hasError)
        #expect(!TypingMatch(typed: "", target: "").isComplete)
    }

    @Test func readsWhatTheServerSends() throws {
        let json = #"{"day":"2026-12-21","start_minutes":null,"is_seen":true,"started_at":"2026-12-21T18:50:00+00:00","outcome":"lieDown","reason":null,"finished_at":null}"#
        let day = try API.decode(RoutineDay.self, from: Data(json.utf8))
        #expect(day.outcome == .lieDown)
        #expect(day.startedAt == at(12, 50))
    }
}
