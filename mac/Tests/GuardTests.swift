import Foundation
import Synchronization
import Testing
@testable import AlfonsoMac

private let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!
private let evening = monday.addingTimeInterval(12 * 3600)

private func group(_ name: String, _ sites: [String] = ["example.com"], id: UUID = UUID()) -> MacGroup {
    MacGroup(id: id, name: name, sites: sites, schedule: BlockSchedule(rules: [.init(name: name, kind: .daily, days: Set(0 ..< 7), start: 8 * 60, end: 13 * 60)]))
}

struct SealTests {
    private let plan = MacPlan(groups: [group("Foco")])

    @Test func acceptsWhatLoosensNothing() {
        var more = plan
        more.groups[0].sites.append("example.org")
        #expect(Seal.judge(sealed: nil, found: plan, now: monday) == .accept(plan))
        #expect(Seal.judge(sealed: plan, found: plan, now: monday) == .nothing)
        #expect(Seal.judge(sealed: plan, found: more, now: monday) == .accept(more))
        #expect(Seal.judge(sealed: plan, found: MacPlan(), now: evening) == .accept(MacPlan()))
    }

    @Test func putsBackWhatWasLoosenedByHand() {
        var other = MacPlan(groups: [group("Nuevo")])
        #expect(Seal.judge(sealed: plan, found: MacPlan(), now: monday) == .restore(plan))
        #expect(Seal.judge(sealed: plan, found: nil, now: monday) == .restore(plan))
        #expect(Seal.judge(sealed: plan, found: nil, now: evening) == .nothing)
        // What was added stays.
        other.groups.append(plan.groups[0])
        #expect(Seal.judge(sealed: plan, found: MacPlan(groups: [other.groups[0]]), now: monday) == .restore(other))
    }

    @Test func theFilterNeverGoes() {
        let filtered = MacPlan(blocksAdult: true)
        #expect(Seal.judge(sealed: filtered, found: MacPlan(), now: evening) == .restore(filtered))
        #expect(Seal.judge(sealed: filtered, found: nil, now: evening) == .restore(filtered))
    }

    @Test func theInstallerWritesAValidService() async throws {
        let script = GuardInstaller.script(source: "/tmp/it's here/AlfonsoGuard", uid: 501)
        let check = await Shell.run("sh", ["-n"], input: script)
        #expect(check.isGood, "\(check.problem)")
        let start = try #require(script.range(of: "<?xml")), end = try #require(script.range(of: "</plist>"))
        let plist = try #require(PropertyListSerialization.propertyList(from: Data(script[start.lowerBound ..< end.upperBound].utf8), format: nil) as? [String: Any])
        #expect(plist["ProgramArguments"] as? [String] == [GuardPlace.program, "501"])
        #expect(plist[GuardPlace.versionKey] as? Int == GuardPlace.version)
    }
}

/// The plan as the server keeps it.
nonisolated private final class PlanServer: URLProtocol {
    struct Stored { var version = 0; var plan: String? }
    static let stored = Mutex(Stored())

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var status = 200, answer: [String: Any] = [:]
        if request.httpMethod == "PUT" {
            let stream = request.httpBodyStream!
            stream.open()
            let body = (try? JSONSerialization.jsonObject(with: stream)) as? [String: Any] ?? [:]
            Self.stored.withLock { stored in
                if body["base"] as? Int == stored.version { stored = Stored(version: stored.version + 1, plan: body["plan"] as? String) } else { status = 409 }
                answer = ["version": stored.version, "plan": NSNull()]
            }
        } else {
            let known = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "version" }?.value
            Self.stored.withLock { answer = ["version": $0.version, "plan": known == "\($0.version)" ? NSNull() : $0.plan as Any] }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: ["data": answer]))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) @MainActor struct PlanSyncTests {
    private struct Mac { let file: PlanFile; let sync: PlanSync }
    private let api: API

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlanServer.self]
        api = API(token: "x", session: URLSession(configuration: configuration))
        PlanServer.stored.withLock { $0 = .init() }
    }

    private func mac() -> Mac {
        let file = PlanFile(url: .temporaryDirectory.appending(path: "\(UUID().uuidString)/bloqueo.json"))
        return Mac(file: file, sync: PlanSync(file: file))
    }

    @Test func aNewMacTakesThePlan() async throws {
        let one = mac(), two = mac()
        let plan = MacPlan(groups: [group("Foco")], blocksAdult: true)
        try one.file.save(plan, now: evening)
        await one.sync.sync(api, now: evening)
        await two.sync.sync(api, now: evening)
        #expect(try two.file.load() == plan)
        #expect(PlanServer.stored.withLock(\.version) == 1)
        // With nothing new, nothing is sent.
        await two.sync.sync(api, now: evening)
        #expect(PlanServer.stored.withLock(\.version) == 1)
    }

    @Test func changesFromBothSidesJoin() async throws {
        let one = mac(), two = mac()
        try one.file.save(MacPlan(groups: [group("A"), group("B")]), now: evening)
        await one.sync.sync(api, now: evening)
        await two.sync.sync(api, now: evening)

        var first = try one.file.load(), second = try two.file.load()
        first.groups[0].sites = ["example.org"]
        second.groups.remove(at: 1)
        second.groups.append(group("C"))
        try one.file.save(first, now: evening)
        try two.file.save(second, now: evening)
        await one.sync.sync(api, now: evening)
        await two.sync.sync(api, now: evening)
        await one.sync.sync(api, now: evening)

        let plan = try one.file.load()
        #expect(plan == (try two.file.load()))
        #expect(plan.groups.map(\.name) == ["A", "C"] && plan.groups[0].sites == ["example.org"])
    }

    @Test func anotherMacCannotOpenWhatIsBlockedHere() async throws {
        let one = mac(), two = mac()
        let plan = MacPlan(groups: [group("Foco")])
        try one.file.save(plan, now: evening)
        await one.sync.sync(api, now: evening)
        await two.sync.sync(api, now: evening)
        try one.file.save(MacPlan(), now: evening)
        await one.sync.sync(api, now: evening)

        await two.sync.sync(api, now: monday)
        #expect(try two.file.load() == plan)
        #expect(PlanServer.stored.withLock(\.version) == 2)
        // It goes once its hours end, and never comes back on the other one.
        await two.sync.sync(api, now: evening)
        #expect(try two.file.load() == MacPlan())
        #expect(PlanServer.stored.withLock(\.version) == 2)
    }
}
