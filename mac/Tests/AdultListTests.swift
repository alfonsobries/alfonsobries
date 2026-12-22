import Foundation
import Testing
@testable import AlfonsoMac

struct AdultListTests {
    private let folder = URL.temporaryDirectory.appending(path: "adult-\(UUID().uuidString)")

    private func list(of count: Int, named name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(("# Title\n" + (0 ..< count).map { "site\($0).example" }.joined(separator: "\n")).utf8).write(to: url)
        return url
    }

    @Test func readsOneDomainPerLine() {
        #expect(AdultList.parse(Data("# Title: x.y\n\nexample.com\r\nexample.org\nlocalhost\n<a href=x.y>\n".utf8)) == ["example.com", "example.org"])
    }

    @Test func keepsTheCopyItHas() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = try list(of: AdultList.minimum, named: "kept.txt")
        let adult = AdultList(file: kept, sources: [folder.appending(path: "missing.txt")])
        await adult.renew(at: .now)
        #expect(adult.sites.count == AdultList.minimum)
        await adult.renew(at: .now.addingTimeInterval(AdultList.age + 60))
        #expect(adult.sites.count == AdultList.minimum)
        #expect(adult.hasFailed)
    }

    @Test func aPlanFromBeforeStillLoads() throws {
        let plan = try JSONDecoder().decode(MacPlan.self, from: Data(#"{"groups":[],"isEverythingFree":true}"#.utf8))
        #expect(plan.isEverythingFree)
        #expect(!plan.blocksAdult)
        let saved = try JSONDecoder().decode(MacPlan.self, from: JSONEncoder().encode(MacPlan(blocksAdult: true)))
        #expect(saved.blocksAdult)
    }

    @Test func onceOnItStaysOn() throws {
        let file = PlanFile(url: folder.appending(path: "bloqueo.json"))
        defer { try? FileManager.default.removeItem(at: folder) }
        try file.save(MacPlan(blocksAdult: true))
        try file.save(MacPlan(isEverythingFree: true))
        #expect(try file.load() == MacPlan(isEverythingFree: true, blocksAdult: true))
        #expect(BlockCommand.run(["--adultos", "no"], file: file) != 0)
        #expect(try file.load().blocksAdult)
    }

    /// Against the real list, to know it still is where it was and how long it takes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ADULT_LIST"] != nil), arguments: AdultList.sources) func downloads(_ source: URL) async {
        defer { try? FileManager.default.removeItem(at: folder) }
        let adult = AdultList(file: folder.appending(path: "list.txt"), sources: [source])
        await adult.renew(at: .now)
        #expect(adult.sites.count > 200_000)
        for normal in ["google.com", "youtube.com", "github.com", "wikipedia.org", "reddit.com", "x.com"] {
            #expect(Sites.match("https://\(normal)/", in: adult.sites) == nil)
        }
        let clock = ContinuousClock()
        let time = clock.measure { for index in 0 ..< 10_000 { _ = Sites.match("https://a.b\(index).example.com/x", in: adult.sites) } }
        print("MATCH 10k", time)
    }
}
