import Foundation
import Testing
@testable import AlfonsoMac

struct SitesTests {
    @Test func readsPastedLists() {
        let text = """
        # comentario
        Example.com, https://www.example.org/ruta?x=1
        0.0.0.0 ads.example.net  # hosts
        *.example.edu
        example.com
        127.0.0.1 localhost
        com
        """
        #expect(Sites.parse(text) == ["example.com", "example.org", "ads.example.net", "example.edu"])
    }

    @Test(arguments: [
        ("https://example.com/", true),
        ("http://m.example.com:8080/a", true),
        ("https://EXAMPLE.com./", true),
        ("view-source:https://example.com/a", true),
        ("https://www-example-com.translate.goog/a?_x_tr_sl=en", true),
        ("https://notexample.com/", false),
        ("https://example.com.mx/", false),
        ("https://other.org/?u=https://example.com", false),
        ("data:text/html,example.com", false),
        ("", false),
    ])
    func matchesTheSiteAndWhatIsUnderIt(address: String, blocked: Bool) {
        #expect((Sites.match(address, in: ["example.com"]) != nil) == blocked)
    }

    @Test func freesOnlyWhatWasAskedFor() {
        let sites: Set = ["example.com", "example.org"]
        #expect(Sites.paused("https://m.example.com/a", in: sites, except: ["example.com"]) == nil)
        #expect(Sites.paused("https://example.org/", in: sites, except: ["example.com"]) == "example.org")
        #expect(Sites.paused("https://example.com/", in: sites, except: ["m.example.com"]) == "example.com")
        #expect(Sites.paused("https://m.example.com/", in: ["example.com", "m.example.com"], except: ["m.example.com"]) == nil)
    }

    @Test func translatorKeepsHyphens() {
        #expect(Sites.host(of: "https://my--site-example-com.translate.goog/") == "my-site.example.com")
    }

    @Test func thePageSaysNothingOfTheSite() throws {
        let address = PausePage.address(until: nil)
        #expect(Sites.match(address, in: ["example.com"]) == nil)
        let html = try #require(Data(base64Encoded: String(address.split(separator: ",")[1])))
        #expect(String(decoding: html, as: UTF8.self).contains("En pausa"))
    }
}

struct PlanTests {
    private let json = Data(#"{"groups":[{"name":"Foco","sites":["https://www.example.com/x"],"apps":["com.example.app"],"rules":[{"days":[0,1],"start":"09:00","end":"12:30"}],"breaks":[{"start":"10:00","length":10}]}]}"#.utf8)

    private func file() -> PlanFile { PlanFile(url: .temporaryDirectory.appending(path: "\(UUID().uuidString)/bloqueo.json")) }

    @Test func importsAndBlocksOnTime() throws {
        let plan = try PlanImport.read(json).merged(into: MacPlan())
        // 2026-12-21 is a Monday.
        func at(_ day: Int, _ hour: Int, _ minute: Int) throws -> Date { try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))) }
        #expect(try plan.blockedGroups(at: at(21, 9, 0)).map(\.name) == ["Foco"])
        #expect(try plan.blockedGroups(at: at(21, 10, 5)).isEmpty)
        #expect(try plan.blockedGroups(at: at(21, 12, 30)).isEmpty)
        #expect(try plan.blockedGroups(at: at(23, 9, 0)).isEmpty)
    }

    @Test func allDayNeverStops() throws {
        let plan = try PlanImport.read(Data(#"{"groups":[{"name":"Fijo","sites":["example.com"],"rules":[{"start":"00:00","end":"00:00"}]}]}"#.utf8)).merged(into: MacPlan())
        let schedule = plan.groups[0].schedule
        #expect(schedule.rules[0].isAllDay)
        #expect((0 ..< BlockSchedule.week).allSatisfy(schedule.isScheduled))
        #expect(schedule.change(after: .now) == nil)
        #expect(BlockText.reason(schedule, at: .now) == "Todo el día")
        #expect(BlockText.describe(schedule.rules[0]) == "Todos los días · todo el día")
    }

    @Test func importingAgainKeepsWhatTheFileLeavesOut() throws {
        let plan = try PlanImport.read(json).merged(into: MacPlan())
        let again = try PlanImport.read(Data(#"{"groups":[{"name":"foco","sites":["example.org"]}]}"#.utf8)).merged(into: plan)
        #expect(again.groups.count == 1)
        #expect(again.groups[0].sites == ["example.org"])
        #expect(again.groups[0].apps == ["com.example.app"])
        #expect(again.groups[0].schedule == plan.groups[0].schedule)
    }

    @Test(arguments: ["9", "24:00", "09:60", "a:b", "-1:00"])
    func refusesBadTimes(text: String) {
        #expect(throws: PlanImport.Failure.self) { try PlanImport.minutes(text) }
    }

    @Test func aBrokenFileIsNeverReplacedByAnEmptyPlan() throws {
        let file = file()
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: file.url)
        #expect(throws: PlanFile.Failure.self) { try file.load() }
        #expect(BlockCommand.run(["--adultos", "si"], file: file) == 1)
        #expect(try Data(contentsOf: file.url) == Data("nope".utf8))
    }

    @Test func onlyThisUserCanReadTheFile() throws {
        let file = file()
        try file.save(PlanImport.read(json).merged(into: MacPlan()))
        #expect(try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.load().groups.count == 1)
    }

    @Test func whatIsBlockedCanOnlyGrow() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9)))
        let plan = try PlanImport.read(json).merged(into: MacPlan())
        func changed(_ edit: (inout MacGroup) -> Void) -> MacPlan {
            var plan = plan
            edit(&plan.groups[0])
            return plan
        }
        let file = file()
        try file.save(plan, now: now)
        for looser in [MacPlan(), changed { $0.sites = [] }, changed { $0.apps = [] }, changed { $0.schedule.rules[0].isOn = false }, changed { $0.schedule.breaks.append(.init(start: 9 * 60, length: 60)) },
                       changed { $0.schedule.manual = .unblock(until: now.addingTimeInterval(600)) }] {
            #expect(throws: PlanFile.Failure.self) { try file.save(looser, now: now) }
        }
        #expect(try file.load() == plan)
        try file.save(changed { $0.sites.append("example.org") }, now: now)
        // Out of its hours it is anybody's to change.
        try file.save(MacPlan(), now: now.addingTimeInterval(12 * 3600))
        #expect(try file.load().groups.isEmpty)
    }

    @Test(arguments: ["--desbloquear", "--bloquear"]) func nothingOpensEverything(command: String) {
        #expect(BlockCommand.run([command], file: file()) == 64)
    }
}
