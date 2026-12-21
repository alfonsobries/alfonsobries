import Foundation
import Testing
@testable import AlfonsoMac

struct PlantTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return calendar
    }()

    private let plants = Plants(plants: [
        Plant(name: "Helecho", weekdays: [0, 2, 4], amount: 1000, since: "2026-12-21"), Plant(name: "Cactus", weekdays: [0], amount: 200, since: "2026-12-21"),
    ])

    /// 2026-12-21 is a Monday.
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 21) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func names(_ now: Date, _ days: [String: RoutineDay] = [:]) -> [String] { plants.due(at: now, days, calendar: calendar).map(\.name) }
    private func phase(_ now: Date, _ day: RoutineDay? = nil) -> Plants.Phase {
        plants.phase(at: now, day.map { [$0.day: $0] } ?? [:], calendar: calendar)
    }

    @Test func aMissedDayWaitsForTheNext() {
        let done = ["2026-12-21": RoutineDay(day: "2026-12-21", outcome: .done)]
        #expect(names(at(10, 0)) == ["Helecho", "Cactus"])
        #expect(names(at(12, 0), done).isEmpty)
        #expect(names(at(10, 0, day: 22)) == ["Helecho", "Cactus"])
        #expect(names(at(10, 0, day: 22), done).isEmpty)
        #expect(names(at(10, 0, day: 23), done) == ["Helecho"])
        #expect(names(at(10, 0, day: 20)).isEmpty)
    }

    @Test func tellsFiveMinutesBefore() {
        #expect(phase(at(9, 54)) == .idle)
        #expect(phase(at(9, 55)) == .announce)
        #expect(phase(at(18, 0)) == .idle)
        #expect(plants.coverMinute(from: at(9, 55), calendar: calendar) == 600)
        #expect(plants.coverMinute(from: at(11, 2, 30), calendar: calendar) == 11 * 60 + 8)
    }

    @Test func coversUntilItIsDone() {
        var day = RoutineDay(day: "2026-12-21", startMinutes: 600)
        #expect(phase(at(9, 57), day) == .soon(at: at(10, 0)))
        #expect(phase(at(10, 0), day) == .locked(until: at(10, 3)))
        #expect(phase(at(11, 0), day) == .announce)
        day.startedAt = at(10, 0)
        #expect(phase(at(10, 2), day) == .locked(until: at(10, 3)))
        #expect(phase(at(11, 0), day) == .checkIn)
        day.outcome = .done
        #expect(phase(at(11, 0), day) == .idle)
    }

    @Test func isPutOffOnlyOnce() {
        let store = PlantStore(name: "plantas", standard: plants, api: API(token: "") {}, cache: DiskCache(name: "test-\(UUID().uuidString)"))
        store.change { $0.startMinutes = 600 }
        store.delay(30)
        #expect(store.today()?.startMinutes == 600)
        store.delay(15)
        store.delay(60)
        #expect(store.today()?.startMinutes == 615)
        #expect(!store.canDelay(.now))
    }

    @Test func saysTheAmount() {
        #expect(plants.plants.map(\.amountText) == ["1 litro", "200 ml"])
        #expect(Plant(name: "", weekdays: [], amount: 1500, since: "").amountText == "1.5 litros")
    }

    @Test func sendsWhatTheServerExpects() throws {
        let sent = try JSONDecoder().decode([String: JSON].self, from: JSONEncoder().encode(plants))
        #expect(sent["start"] == .int(600))
        #expect(sent["plants"] != nil)
    }
}
