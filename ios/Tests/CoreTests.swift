@testable import Alfonso
import CoreLocation
import Foundation
import Testing

@MainActor
@Suite struct StreamTests {
    @Test(arguments: [
        ("Hola", " Saida", 4, "Hola Saida"),
        // A piece that arrives twice, or that the reply already had.
        ("Hola Saida", " Saida", 4, "Hola Saida"),
        ("Hola Sai", " Saida", 4, "Hola Saida"),
        // The server counts like JavaScript: an emoji is two.
        ("☕️🛒", " listo", 4, "☕️🛒 listo"),
        ("", "Hola", 0, "Hola"),
    ])
    func joinsPieces(text: String, delta: String, offset: Int, expected: String) {
        #expect(AssistantThread.join(text, delta, at: offset) == expected)
    }

    @Test func noticesAMissingPiece() {
        #expect(AssistantThread.join("Hola", "!", at: 9) == nil)
    }
}

@MainActor
@Suite struct PresenceTests {
    private let home = PresenceMonitor.Home(latitude: 19.4326, longitude: -99.1332, radius: 150)

    private func location(metersNorth meters: Double, accuracy: Double) -> CLLocation {
        CLLocation(coordinate: .init(latitude: 19.4326 + meters / 111_000, longitude: -99.1332), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 0, timestamp: .now)
    }

    @Test func tellsHomeFromAway() {
        #expect(PresenceMonitor.place(of: location(metersNorth: 20, accuracy: 10), home: home) == .home)
        #expect(PresenceMonitor.place(of: location(metersNorth: 900, accuracy: 30), home: home) == .away)
    }

    @Test func aVagueFixCountsAsHome() {
        #expect(PresenceMonitor.place(of: location(metersNorth: 900, accuracy: 1200), home: home) == .home)
    }
}

@MainActor
@Suite struct LinkTests {
    @Test func opensLabelsAndApps() throws {
        #expect(try Router.boxToken(in: #require(URL(string: "https://\(Config.labelsHost)/b/abc123"))) == "abc123")
        #expect(try Router.boxToken(in: #require(URL(string: "https://example.com/b/abc123"))) == nil)
        #expect(try Router.boxToken(in: #require(URL(string: "https://\(Config.labelsHost)/b"))) == nil)

        let router = Router()
        try router.open(#require(URL(string: "alfonsobries://aires")))
        #expect(router.app == .climate)
        #expect(router.tab == .apps)
    }

    @Test func aLinkNeverPairsAMachine() throws {
        let before = Machine.shared.pairing
        try Router().open(#require(URL(string: "alfonsobries://machine?url=http://x.ts.net&password=otra")))
        #expect(Machine.shared.pairing == before)
    }
}

@MainActor
@Suite struct TextTests {
    @Test func splitsATranslationFromItsAdvice() {
        let (text, advice) = Translation.split("```\nCan we move it?\n```\n\nSay **move**, not *change*.")
        #expect(text == "Can we move it?")
        #expect(advice == "Say **move**, not *change*.")
        #expect(Translation.split("Hello").text == "Hello")
        #expect(Translation.split("```text\nHello").text == "Hello")
    }

    @Test(arguments: [("85", 85.0), ("1,50", 1.5), ("$ 420.90", 420.9), ("0", nil), ("", nil), ("1.2.3", nil)])
    func readsAmounts(text: String, amount: Double?) {
        #expect(ExpenseEditor.parse(text) == amount)
    }

    @Test func keepsTemperaturesWithinTheUnit() {
        let limits = ClimateUnit.Capabilities(modes: [], fanSpeeds: [], swings: [], minTemperature: 16, maxTemperature: 30, halfDegrees: true, eco: false, turbo: false)
        #expect(limits.clamp(23.7) == 23.5)
        #expect(limits.clamp(40) == 30)
        #expect(limits.clamp(3) == 16)
    }

    @Test func packsLabelsOnThePage() throws {
        #expect(LabelSheet.grid(.large) == (2, 2))
        #expect(LabelSheet.grid(.small).columns == 3)
        let url = try #require(URL(string: "https://example.com/b/abc"))
        let code = try #require(LabelSheet.modules(url))
        #expect(code.allSatisfy { $0.count == code.count })
        // Its corner is the finder pattern: seven dark squares in a row.
        #expect(code[0].prefix(8) == [true, true, true, true, true, true, true, false])
    }
}

@Suite struct BlockScheduleTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return calendar
    }()

    /// 2026-12-14 is a Monday.
    private func date(day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 14 + day, hour: hour, minute: minute))!
    }

    private var weekend: BlockSchedule.Rule { .init(name: "Fin", kind: .range, start: 20 * 60, end: 22 * 60, startDay: 4, endDay: 6) }
    private var nights: BlockSchedule.Rule { .init(name: "Noches", kind: .daily, days: [0, 1, 2, 3], start: 23 * 60, end: 7 * 60) }

    @Test func aWeekendRangeRunsFromFridayNightToSunday() {
        let schedule = BlockSchedule(rules: [weekend])
        #expect(!schedule.isBlocked(at: date(day: 4, 19, 59), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 4, 20), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 5, 13), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 6, 21, 59), calendar: calendar))
        #expect(!schedule.isBlocked(at: date(day: 6, 22), calendar: calendar))
    }

    @Test func aDailyRuleRunsPastMidnightIntoTheNextDay() {
        let schedule = BlockSchedule(rules: [nights])
        #expect(schedule.isBlocked(at: date(day: 3, 23, 30), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 4, 6, 59), calendar: calendar))
        #expect(!schedule.isBlocked(at: date(day: 4, 23, 30), calendar: calendar))
        #expect(!schedule.isBlocked(at: date(day: 0, 12), calendar: calendar))
    }

    @Test func aRangeFromSundayToMondayWrapsTheWeek() {
        let schedule = BlockSchedule(rules: [.init(name: "Domingo", kind: .range, start: 22 * 60, end: 8 * 60, startDay: 6, endDay: 0)])
        #expect(schedule.isBlocked(at: date(day: 6, 23), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 0, 7), calendar: calendar))
        #expect(!schedule.isBlocked(at: date(day: 0, 9), calendar: calendar))
    }

    @Test func blockingByHandWinsUntilItEnds() {
        var schedule = BlockSchedule(rules: [weekend])
        schedule.manual = .unblock(until: date(day: 5, 14))
        #expect(!schedule.isBlocked(at: date(day: 5, 13), calendar: calendar))
        #expect(schedule.isBlocked(at: date(day: 5, 14), calendar: calendar))
        schedule.manual = .block(until: nil)
        #expect(schedule.isBlocked(at: date(day: 1, 10), calendar: calendar))
        #expect(schedule.change(after: date(day: 1, 10), calendar: calendar) == nil)
    }

    @Test func tellsWhenTheNextChangeIs() {
        let schedule = BlockSchedule(rules: [weekend])
        #expect(schedule.change(after: date(day: 4, 10), calendar: calendar) == date(day: 4, 20))
        #expect(schedule.change(after: date(day: 5, 10), calendar: calendar) == date(day: 6, 22))
    }

    @Test func anOffRuleNeverBlocks() {
        var rule = weekend
        rule.isOn = false
        #expect(!BlockSchedule(rules: [rule]).isBlocked(at: date(day: 5, 13), calendar: calendar))
    }
}
