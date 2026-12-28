import FamilyControls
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

        #expect(try Router.deviceCode(in: #require(URL(string: "alfonsobries://entrar/abcd2345"))) == "ABCD2345")
        #expect(try Router.deviceCode(in: #require(URL(string: "alfonsobries://entrar/abc"))) == nil)
        #expect(try Router.deviceCode(in: #require(URL(string: "https://example.com/abcd2345"))) == nil)

        let router = Router()
        try router.open(#require(URL(string: "alfonsobries://entrar/ABCD2345")))
        #expect(router.deviceCode == "ABCD2345")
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

@Suite struct BlockingTests {
    /// Minutes since Monday 00:00, and the calendar weekday (Sunday is 1), hour and minute.
    @Test(arguments: [
        (0, 2, 0, 0),
        (5_760 + 1_200, 6, 20, 0),
        (8_640 + 1_410, 1, 23, 30),
        (10_080 + 60, 2, 1, 0),
    ] as [(Int, Int, Int, Int)])
    func turnsMinutesOfTheWeekIntoCalendarDays(minute: Int, weekday: Int, hour: Int, minuteOfHour: Int) {
        let parts = Blocking.components(minute)
        #expect(parts.weekday == weekday && parts.hour == hour && parts.minute == minuteOfHour)
    }

    @Test func explainsWhyAScheduleCantBeSaved() {
        let daily = BlockSchedule.Rule(name: "Noches", kind: .daily, days: [], start: 22 * 60, end: 22 * 60 + 10)
        #expect(BlockText.problem(with: daily) == "Elige al menos un día.")
        var short = daily
        short.days = [0]
        #expect(BlockText.problem(with: short) == "Tiene que durar al menos 15 minutos.")
        var fine = short
        fine.end = 7 * 60
        #expect(BlockText.problem(with: fine) == nil)
    }

    private static let weekend = BlockSchedule.Rule(name: "Fin de semana", kind: .daily, days: [5, 6], start: 7 * 60, end: 19 * 60)
    private static let saturday = 5 * 24 * 60

    @Test func takesTheBreaksOutOfTheBlockedStretches() {
        let schedule = BlockSchedule(rules: [Self.weekend], breaks: [.init(start: 10 * 60, length: 15), .init(start: 13 * 60, length: 15), .init(start: 16 * 60, length: 15)])
        let day = Self.saturday
        #expect(Array(schedule.blockedWindows.prefix(4)) == [
            day + 7 * 60 ... day + 10 * 60 - 1,
            day + 10 * 60 + 15 ... day + 13 * 60 - 1,
            day + 13 * 60 + 15 ... day + 16 * 60 - 1,
            day + 16 * 60 + 15 ... day + 19 * 60 - 1,
        ])
        #expect(schedule.blockedWindows.count == 8)
        #expect(schedule.isScheduled(minute: day + 10 * 60 + 5) == false)
        #expect(schedule.isScheduled(minute: day + 10 * 60 + 15))
        #expect(schedule.isScheduled(minute: day + 6 * 60) == false)
    }

    @Test func joinsAStretchThatRunsPastTheEndOfTheWeek() {
        let nights = BlockSchedule(rules: [.init(name: "Noche", kind: .daily, days: [6], start: 22 * 60, end: 7 * 60)])
        #expect(nights.blockedWindows == [Self.saturday + 24 * 60 + 22 * 60 ... BlockSchedule.week + 7 * 60 - 1])
    }

    @Test func refusesAPlanTheSystemCantWatch() {
        let breaks = (0 ..< 11).map { BlockSchedule.Break(start: 8 * 60 + $0 * 60, length: 15) }
        let busy = BlockGroup(name: "Muchos", schedule: BlockSchedule(rules: [Self.weekend], breaks: breaks))
        #expect(busy.monitors == 25)
        #expect(BlockText.problem(with: Blocking.Plan(groups: [busy])) != nil)
        let fine = BlockGroup(name: "Pocos", schedule: BlockSchedule(rules: [Self.weekend]))
        #expect(fine.monitors == 3)
        #expect(BlockText.problem(with: Blocking.Plan(groups: [fine])) == nil)
    }

    @Test func readsAPlanFromBeforeGroups() throws {
        struct Before: Encodable {
            var selection = FamilyActivitySelection()
            var schedule: BlockSchedule
        }
        let old = try JSONEncoder().encode(Before(schedule: BlockSchedule(rules: [.init(name: "Noches", kind: .daily, days: [0])])))
        let plan = try JSONDecoder().decode(Blocking.Plan.self, from: old)
        #expect(plan.groups.count == 1)
        #expect(plan.groups.first?.schedule.rules.first?.name == "Noches")
        #expect(plan.groups.first?.schedule.breaks.isEmpty == true)
    }

    @Test func readsGroupsFromALink() throws {
        let json = #"{"groups":[{"name":"Redes","rules":[{"name":"Fin de semana","days":[5,6],"start":420,"end":1140}],"breaks":[{"start":780,"length":30}]},{"name":"Chat","rules":[{"name":"Fin de semana","days":[5,6],"start":420,"end":1140}],"freeFor":120}]}"#
        let data = Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let setup = try #require(BlockingSetup(url: URL(string: "alfonsobries://bloqueo/configurar?datos=\(data)")!))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var kept = BlockGroup(name: "redes")
        kept.schedule.rules = [.init(name: "Vieja", kind: .daily, days: [0])]
        let groups = setup.groups(replacing: [kept], now: now)
        #expect(groups.map(\.name) == ["Redes", "Chat"])
        #expect(groups[0].id == kept.id)
        #expect(groups[0].schedule.rules.map(\.name) == ["Fin de semana"])
        #expect(groups[0].schedule.breaks == [.init(id: groups[0].schedule.breaks[0].id, start: 780, length: 30)])
        #expect(groups[1].schedule.manual == .unblock(until: now.addingTimeInterval(7200)))
        #expect(BlockingSetup(url: URL(string: "alfonsobries://bloqueo")!) == nil)
    }
}

@Suite struct UnlockTests {
    @Test func onlyWhatIsInAGroupCanBeAskedFor() {
        func rule(site: Bool, listed: Bool = false, group: Bool, covering: Bool = true, filter: Bool) -> AskRule {
            AskRule.decide(isSite: site, isListed: listed, isInGroup: group, isGroupCovering: covering, filtersWeb: filter)
        }
        #expect(rule(site: false, group: true, filter: true) == .named)
        #expect(rule(site: false, group: false, filter: false) == .refused)
        #expect(rule(site: true, listed: true, group: true, filter: true) == .named)
        #expect(rule(site: true, group: true, filter: false) == .named)
        #expect(rule(site: true, group: false, filter: true) == .refused)
        // It may be the filter's: only while its group covers it, and never by name.
        #expect(rule(site: true, group: true, filter: true) == .unnamed)
        #expect(rule(site: true, group: true, covering: false, filter: true) == .refused)
    }

    @Test func aDraftLeftBehindIsNotOpened() {
        let draft = Unlocks.Draft(groupName: "Redes", name: "Instagram")
        #expect(draft.subject == "Instagram")
        #expect(draft.isFresh(at: draft.madeAt.addingTimeInterval(60)))
        #expect(!draft.isFresh(at: draft.madeAt.addingTimeInterval(11 * 60)))
    }

    @Test func aWidgetSaysHowItsGroupIs() {
        let now = Date.now
        var group = BlockBoard.Group(id: UUID(), name: "Redes", schedule: BlockSchedule(manual: .block(until: now.addingTimeInterval(3600))))
        #expect(group.state(at: now) == .blocked)
        #expect(group.state(at: now.addingTimeInterval(3601)) == .open)
        #expect(group.moments(from: now) == [now, now.addingTimeInterval(3600)])
        group.waitingUntil = now.addingTimeInterval(600)
        #expect(group.state(at: now) == .waiting)
        group.givenUntil = now.addingTimeInterval(900)
        #expect(group.state(at: now) == .given(until: now.addingTimeInterval(900)))
        #expect(group.state(at: now.addingTimeInterval(901)) == .blocked)
        #expect(group.moments(from: now).count == 4)
    }

    @Test func aShieldFitsItsChoices() {
        #expect(Unlocks.shieldChoices.count == 2)
        #expect(Unlocks.shieldChoices.allSatisfy(Unlocks.choices.contains))
    }

    @Test func theWebFilterStaysOn() {
        var on = Blocking.Plan()
        on.blocksAdult = true
        #expect(BlockLock.problem(from: on, to: Blocking.Plan(), at: .now) != nil)
        #expect(BlockLock.problem(from: Blocking.Plan(), to: on, at: .now) == nil)
    }

    @Test func freesOneAppWithoutFreeingTheRest() {
        let cut = ShieldCut.cut(applications: Set(["x", "instagram"]), categories: Set<Int>(), domains: Set(["x.com"]), freeApplications: ["instagram"], freeDomains: [])
        #expect(cut.applications == ["x"])
        #expect(cut.categoryExceptions.isEmpty)
        #expect(cut.domains == ["x.com"])
    }

    @Test func freesAnAppInsideABlockedCategory() {
        let cut = ShieldCut.cut(applications: Set<String>(), categories: [7], domains: Set(["x.com"]), freeApplications: ["instagram"], freeDomains: ["x.com"])
        #expect(cut.categories == [7])
        #expect(cut.categoryExceptions == ["instagram"])
        #expect(cut.domains.isEmpty)
        #expect(cut.domainCategoryExceptions == ["x.com"])
    }

    @Test func timeGivenEndsAndRequestsExpire() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let group = UUID()
        let given = Unlocks.Ask(id: 1, group: group, name: "Redes", askedAt: now.addingTimeInterval(-600), status: .approved, until: now.addingTimeInterval(1800))
        let waiting = Unlocks.Ask(id: 2, name: "Chat", askedAt: now.addingTimeInterval(-60))
        let stale = Unlocks.Ask(id: 3, name: "Chat", askedAt: now.addingTimeInterval(-3 * 60 * 60))
        #expect(given.isFree(at: now) && !given.isFree(at: now.addingTimeInterval(1801)))
        #expect(waiting.isWaiting(at: now) && !stale.isWaiting(at: now))
        #expect(Unlocks.free(at: now, in: [given, waiting]).groups == [group])
        #expect(Unlocks.nextEnd(after: now, in: [given, waiting]) == now.addingTimeInterval(1800))
        #expect(Unlocks.free(at: now.addingTimeInterval(3600), in: [given]).groups.isEmpty)
    }
}

@Suite struct LocationHistoryTests {
    @Test func aVisitKeepsItsIdWhenItsEndArrives() {
        let arrival = Date(timeIntervalSince1970: 1_797_700_000)
        let place = CLLocationCoordinate2D(latitude: 20.67361, longitude: -103.34402)
        let first = LocationHistory.visitID(arrival: arrival, coordinate: place)
        #expect(first == LocationHistory.visitID(arrival: arrival, coordinate: place))
        #expect(first != LocationHistory.visitID(arrival: arrival.addingTimeInterval(60), coordinate: place))
    }

    @Test func sendsAnOpenVisitWithoutAnEnd() {
        let point = LocationHistory.Point(id: UUID(), kind: .visit, recordedAt: .now, endedAt: nil, latitude: 20.67, longitude: -103.34, accuracy: 25)
        guard case let .object(fields) = point.json else { Issue.record("Not an object"); return }
        #expect(fields["ended_at"] == .null && fields["kind"] == "visit" && fields["latitude"] == .double(20.67))
    }
}
