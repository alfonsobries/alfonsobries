import Foundation
import Testing
@testable import AlfonsoMac

struct MemoryScanTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let home = NSHomeDirectory()

    private func process(_ pid: Int32, _ parent: Int32, _ command: String, folder: String = "/", hours: Double = 5, megabytes: Int64 = 200) -> ProcessEntry {
        ProcessEntry(pid: pid, parent: parent, started: now.addingTimeInterval(-hours * 3600), memory: megabytes * 1_000_000, program: String(command.prefix { $0 != " " }), command: command, folder: folder)
    }

    private func session(_ pid: Int32, _ name: String, isBusy: Bool, touched: [String: Date] = [:]) -> AgentSession {
        AgentSession(id: name, name: name, pid: pid, folder: home, isBusy: isBusy, updated: now.addingTimeInterval(-7200), touched: touched)
    }

    private func context(_ processes: [ProcessEntry], _ sessions: [AgentSession] = [], managed: Set<Int32> = [], missing: Set<String> = []) -> MemoryContext {
        var context = MemoryContext(processes: processes, sessions: sessions, managed: managed)
        context.own = 9999
        context.now = now
        context.exists = { path in !missing.contains(path) && (!path.hasSuffix("/.git") || path.hasSuffix("/app/.git")) }
        return context
    }

    @Test func anOrphanServerIsLeftOver() throws {
        let app = home + "/Projects/app"
        let items = MemoryScan.groups(context([process(10, 1, "/opt/bin/node /x/node_modules/.bin/vite --port 5173", folder: app), process(11, 10, "/opt/bin/esbuild --service", folder: app)]))
        let item = try #require(items.first)
        #expect(items.count == 1 && item.kind == .servers && item.isReady && item.memory == 400_000_000 && item.members.count == 2)
    }

    @Test func whatASessionStartedFollowsIt() throws {
        let app = home + "/Projects/app"
        let processes = [process(5, 4, "claude"), process(6, 5, "/bin/zsh -c x"), process(7, 6, "/opt/bin/node vite", folder: app), process(8, 6, "/Applications/Blender.app/Contents/MacOS/Blender -b x", folder: app, megabytes: 18000)]
        let busy = MemoryScan.groups(context(processes, [session(5, "Hero", isBusy: true)]))
        #expect(busy.first { $0.kind == .servers }?.verdict == .keep("La usa la sesión «Hero»"))
        // A program without a window is work of the session, not an open app.
        #expect(busy.first { $0.kind == .other }?.verdict == .keep("La usa la sesión «Hero»"))
        #expect(busy.first { $0.kind == .agents }?.memory == 200_000_000)
        let idle = try #require(MemoryScan.groups(context(processes, [session(5, "Hero", isBusy: false)])).first { $0.kind == .servers })
        #expect(idle.canChoose && !idle.isReady && idle.session == "Hero")
    }

    @Test func aSimulatorIsKeptWhileASessionNamesIt() throws {
        let id = "0A17CEBE-ED38-4847-B635-753210466325"
        let processes = [process(20, 1, "launchd_sim /Users/x/Library/Developer/CoreSimulator/Devices/\(id)/data/var/run/launchd_bootstrap.plist"), process(21, 20, "/private/var/run/com.apple.x/SpringBoard")]
        #expect(MemoryScan.groups(context(processes)).first?.isReady == true)
        let used = MemoryScan.groups(context(processes, [session(5, "App", isBusy: false, touched: [id: now.addingTimeInterval(-600)])]))
        #expect(used.first?.canChoose == false)
        let before = MemoryScan.groups(context(processes, [session(5, "App", isBusy: false, touched: [id: now.addingTimeInterval(-36000)])]))
        #expect(before.first?.canChoose == true && before.first?.isReady == false)
    }

    @Test func aDeletedFolderLeavesNothingToKeep() {
        let gone = home + "/Worktrees/app/feat"
        #expect(MemoryScan.groups(context([process(10, 1, "/opt/bin/node server.js", folder: gone)], missing: [gone])).first?.isReady == true)
    }

    @Test func servicesAndWhatMacOSKeepsStay() {
        let items = MemoryScan.groups(context([process(10, 1, "/x/Flock/services/mysql/bin/mysqld"), process(11, 1, "/opt/homebrew/bin/tool dev"), process(12, 1, "/System/Library/a")], managed: [11]))
        #expect(items.count == 3 && items.allSatisfy { !$0.canChoose })
        #expect(items.contains { $0.title == "MySQL" })
    }

    @Test func gradleGoesOnlyWhenNothingBuilds() {
        let daemon = process(10, 1, "/x/java org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.1")
        #expect(MemoryScan.groups(context([daemon])).first?.isReady == true)
        #expect(MemoryScan.groups(context([daemon, process(11, 2, "/x/java -jar /p/gradle-wrapper.jar build")])).first { $0.kind == .builds }?.canChoose == false)
    }

    @Test func compilersAreNotTheAppTheyComeIn() {
        let items = MemoryScan.groups(context([process(10, 1, "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java org.gradle.launcher.daemon.bootstrap.GradleDaemon"), process(11, 1, "/Applications/Xcode.app/Contents/MacOS/Xcode")]))
        #expect(items.first { $0.kind == .builds }?.title == "Gradle")
        #expect(items.filter { $0.kind == .apps }.map(\.title) == ["Xcode"])
    }

    @Test func whoAsksIsNeverClosed() {
        var context = context([process(5, 4, "claude"), process(6, 5, "/bin/zsh -c memoria"), process(7, 6, "/opt/bin/memoria --memoria")])
        context.own = 7
        #expect(MemoryScan.groups(context).first { $0.kind == .agents }?.canChoose == false)
    }

    @Test func commandsDontShowSecrets() {
        #expect(!MemoryScan.safe("stripe listen --api-key sk_test_abcdefgh1234").contains("abcdefgh"))
        #expect(!MemoryScan.safe("tool --password=hola --x").contains("hola"))
        #expect(!MemoryScan.safe("psql postgres://me:clave@host/db").contains("clave"))
        #expect(MemoryScan.safe("vite --port 5173") == "vite --port 5173")
    }

    @Test func readsThisProcess() throws {
        let own = try #require(ProcessTable.entry(getpid()))
        #expect(own.memory > 1_000_000 && own.program.contains("Alfonso") && own.parent > 0)
        #expect(MemoryStatus.read().used > 0)
    }

    @Test func readsOptions() throws {
        let options = try MemoryCommand.Options(["cerrar", "--solo", "servidores,emuladores", "--proyecto", "app", "--si"])
        #expect(options.verb == .close && options.kinds == [.servers, .emulators] && options.project == "app" && options.isSure)
        #expect(throws: SpaceCommand.Problem.self) { try MemoryCommand.Options(["cerrar", "--solo", "nada"]) }
    }
}

struct MainUnitTests {
    private func unit(_ id: String, _ name: String, on: Bool) -> ClimateUnit {
        ClimateUnit(id: id, name: name, online: true, state: .init(power: on, targetTemperature: 24, mode: "cool", fanSpeed: "auto", swing: "off", eco: false, turbo: false, sleep: false),
                    capabilities: .init(modes: [], fanSpeeds: [], swings: [], minTemperature: 16, maxTemperature: 30, halfDegrees: false, eco: false, turbo: false))
    }

    @Test func showsTheMainOneAndThoseThatAreOn() {
        let units = [unit("a", "Sala", on: false), unit("b", "Cocina", on: true), unit("c", "Oficina", on: false)]
        #expect(MainUnit.shown(units, main: "").map(\.id) == ["c", "b"])
        #expect(MainUnit.shown(units, main: "a").map(\.id) == ["a", "b"])
        #expect(MainUnit.shown([unit("a", "Sala", on: false)], main: "").count == 1)
    }
}
