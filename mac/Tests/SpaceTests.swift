import Foundation
import Testing
@testable import AlfonsoMac

/// A home of its own for each test, on the real disk.
private final class Sandbox {
    let home: String

    init() throws {
        let folder = URL.temporaryDirectory.appending(path: "espacio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = try #require(realpath(folder.path, nil))
        defer { free(real) }
        home = String(cString: real)
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    @discardableResult func write(_ path: String, _ text: String = "x") throws -> String {
        let url = URL(filePath: home + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    @discardableResult func git(_ arguments: String..., in folder: String) async throws -> String {
        let result = await Shell.run("git", ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main"] + arguments, in: home + "/" + folder)
        try #require(result.isGood, "\(arguments): \(result.problem)")
        return result.output
    }

    /// A repository with a remote and one worktree on its own branch.
    func repository() async throws -> Worktrees.Entry {
        try write("app/package.json", "{}")
        try write("app/.gitignore", "node_modules\ndist\n.env\n")
        try write("app/.env", "APP_URL=https://app.test\nKEY=1\n")
        try FileManager.default.createDirectory(atPath: home + "/remote", withIntermediateDirectories: true)
        try await git("init", "-q", "--bare", in: "remote")
        try await git("init", "-q", in: "app")
        try await git("add", ".", in: "app")
        try await git("commit", "-qm", "one", in: "app")
        try await git("remote", "add", "origin", home + "/remote", in: "app")
        try await git("push", "-q", "origin", "main", in: "app")
        try await git("worktree", "add", "-q", home + "/copy", "-b", "feat", in: "app")
        return try #require(await Worktrees.list(of: home + "/app").first)
    }

    var cleaner: SpaceCleaner { SpaceCleaner(shield: SpaceShield(home: home), history: SpaceHistory(url: URL(filePath: home + "/historial.jsonl")), forget: { _ in }) }
}

struct DiskMeterTests {
    @Test func sharedBlocksAreFreedOnlyWithTheLastOne() throws {
        let box = try Sandbox()
        let first = try box.write("a/one", String(repeating: "x", count: 3_000_000))
        try FileManager.default.createDirectory(atPath: box.home + "/b", withIntermediateDirectories: true)
        try #require(clonefile(first, box.home + "/b/clone", 0) == 0)
        try FileManager.default.linkItem(atPath: first, toPath: box.home + "/b/link")

        #expect(DiskMeter.measure(box.home + "/a").freed < 100_000)
        #expect(DiskMeter.measure(box.home + "/b").freed < 100_000)
        let both = DiskMeter.measure(box.home)
        #expect(both.freed >= 3_000_000 && both.freed < 3_200_000)
        #expect(both.used == both.freed)
    }

    @Test func partsAddUpInsideTheWhole() throws {
        let box = try Sandbox()
        try box.write("p/node_modules/a/i.js", String(repeating: "x", count: 500_000))
        try box.write("p/src/i.js", String(repeating: "x", count: 200_000))
        let sizes = DiskMeter.measure(box.home, parts: [box.home + "/p/node_modules"])
        #expect(sizes.whole == DiskMeter.measure(box.home))
        #expect(sizes.parts[box.home + "/p/node_modules"] == DiskMeter.measure(box.home + "/p/node_modules"))
    }

    @Test func doesNotFollowLinks() throws {
        let box = try Sandbox()
        try box.write("far/big", String(repeating: "x", count: 2_000_000))
        try FileManager.default.createDirectory(atPath: box.home + "/near", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: box.home + "/near/link", withDestinationPath: box.home + "/far")
        #expect(DiskMeter.measure(box.home + "/near").used < 100_000)
    }
}

struct SpaceShieldTests {
    @Test(arguments: ["Library", "Library/Caches", "Documents", "Projects", ".ssh", ".ssh/id", ".config/x", "Library/Keychains/a", "Library/Mobile Documents/a", ".claude/projects/p/memory", ".claude/projects/p", "Library/Application Support", "PROJECTS", ".SSH/id"])
    func refuses(path: String) throws {
        let box = try Sandbox()
        for file in ["Library/Caches/a", "Documents/a", "Projects/a", ".ssh/id", ".config/x", "Library/Keychains/a", "Library/Mobile Documents/a", ".claude/projects/p/memory/a", "Library/Application Support/a"] { try box.write(file) }
        let shield = SpaceShield(home: box.home)
        #expect(shield.refusal(box.home + "/" + path, action: .trash) != nil)
        #expect(shield.refusal(box.home + "/" + path, action: .delete) != nil)
    }

    @Test func refusesWhatIsOutsideOrDisguised() throws {
        let box = try Sandbox()
        try box.write("real/file")
        try box.write("Library/Caches/tool/file")
        try FileManager.default.createSymbolicLink(atPath: box.home + "/link", withDestinationPath: box.home + "/real")
        let shield = SpaceShield(home: box.home)
        for path in ["/", "/System", "/usr/local", box.home, box.home + "/", box.home + "/real/../real/file", box.home + "/link/file", "real/file", ""] {
            #expect(shield.refusal(path, action: .delete) != nil, "\(path)")
        }
        #expect(shield.refusal(box.home + "/real/file", action: .trash) == nil)
        #expect(shield.refusal(box.home + "/Library/Caches/tool", action: .delete) == nil)
    }

    @Test func refusesARepositoryAtAnyLevel() throws {
        let box = try Sandbox()
        try box.write("stuff/deep/app/.git/HEAD")
        #expect(SpaceShield(home: box.home).refusal(box.home + "/stuff", action: .trash) != nil)
        #expect(SpaceShield(home: box.home).refusal(box.home + "/stuff/deep/app/.git", action: .delete) != nil)
    }
}

struct ProjectScanTests {
    @Test func findsOnlyWhatCanBeMadeAgain() async throws {
        let box = try Sandbox()
        _ = try await box.repository()
        for file in ["app/node_modules/a/i.js", "app/dist/i.js", "app/build/keep.txt", "app/vendor/mine.php", "app/src/coverage/notes.md"] { try box.write(file) }
        let checkout = Checkout(path: box.home + "/app", isRepository: true)
        let kept = await ProjectScan.disposable(ProjectScan.walk(checkout).found, in: checkout)
        #expect(Set(kept.map(\.path)) == [box.home + "/app/node_modules", box.home + "/app/dist"])
    }

    @Test func leavesWhatGitFollows() async throws {
        let box = try Sandbox()
        _ = try await box.repository()
        try box.write("app/node_modules/patched/i.js")
        try await box.git("add", "-f", "node_modules/patched/i.js", in: "app")
        let checkout = Checkout(path: box.home + "/app", isRepository: true)
        #expect(await ProjectScan.disposable(ProjectScan.walk(checkout).found, in: checkout).isEmpty)

        let item = SpaceItem(.nodeModules, title: "node_modules", owner: "app", paths: [box.home + "/app/node_modules"], action: .delete, checkout: checkout.path)
        #expect(await box.cleaner.clean(item).problem != nil)
        #expect(Disk.exists(box.home + "/app/node_modules/patched/i.js"))
    }

    @Test func recentOrOpenProjectsAskFirst() {
        let now = Date.now
        #expect(ProjectScan.verdict(lastUsed: now.addingTimeInterval(-10 * 86400), process: nil, now: now) == .ready)
        #expect(ProjectScan.verdict(lastUsed: now.addingTimeInterval(-86400), process: nil, now: now) != .ready)
        #expect(ProjectScan.verdict(lastUsed: now.addingTimeInterval(-90 * 86400), process: "node", now: now) != .ready)
        #expect(ProjectScan.verdict(lastUsed: nil, process: nil, now: now) != .ready)
    }

    @Test func readsWhoIsWorkingWhere() {
        let open = OpenFolders(lsof: "p1\ncnode\nfcwd\nn/a/app/api\np2\nczsh\nfcwd\nn/a/application\n")
        #expect(open.process(in: "/a/app") == "node")
        #expect(open.process(in: "/a/appl") == nil)
    }
}

struct WorktreeTests {
    private let old = Date.now.addingTimeInterval(-30 * 86400)

    private func verdict(_ entry: Worktrees.Entry, open: OpenFolders = OpenFolders()) async -> SpaceItem.Verdict { await Worktrees.verdict(entry, open: open, lastUsed: old) }

    @Test func goesWhenNothingIsLost() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        try box.write("copy/.env", "APP_URL=https://copy.test\nKEY=1\nCACHE_PREFIX=copy\n")
        #expect(await verdict(entry) == .ready)
        let outcome = await box.cleaner.clean(SpaceItem(.worktrees, title: "feat", owner: "app", paths: [entry.path], action: .worktree(repository: entry.repository)))
        #expect(outcome.problem == nil)
        #expect(!Disk.exists(entry.path))
        #expect(try await box.git("branch", "--list", "feat", in: "app").contains("feat"))
    }

    @Test func staysWithUnsavedWork() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        try box.write("copy/new.txt")
        #expect(await verdict(entry) == .keep("Tiene 1 cambio sin guardar"))
        // Even if it was clean when it was chosen.
        let outcome = await box.cleaner.clean(SpaceItem(.worktrees, title: "feat", owner: "app", paths: [entry.path], action: .worktree(repository: entry.repository)))
        #expect(outcome.problem != nil)
        #expect(Disk.exists(entry.path + "/new.txt"))
    }

    @Test func staysWithCommitsOfItsOwn() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        try box.write("copy/new.txt")
        try await box.git("add", ".", in: "copy")
        try await box.git("commit", "-qm", "two", in: "copy")
        #expect(await verdict(entry) == .keep("Tiene commits que no están en el remoto"))
    }

    @Test func staysWhileInUseOrLocked() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        #expect(await verdict(entry, open: OpenFolders(lsof: "p1\ncnode\nn\(entry.path)/src\n")) == .keep("En uso ahora por node"))
        try await box.git("worktree", "lock", "--reason", "claude (pid \(getpid()) start x)", entry.path, in: "app")
        #expect(await verdict(entry) == .keep("Trabaja ahí una sesión de Claude"))
        try await box.git("worktree", "unlock", entry.path, in: "app")
        try await box.git("worktree", "lock", entry.path, in: "app")
        #expect(await verdict(entry) == .keep("Lo bloqueaste en git"))
    }

    @Test func asksForWhatHasNoOtherCopy() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        try box.write("copy/.env", "APP_URL=https://app.test\nKEY=2\n")
        #expect(await verdict(entry) == .review("Su .env es distinto al del proyecto"))
    }

    @Test func agentSkillsAreNotWork() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        try box.write("copy/.agents/skills/tool/SKILL.md")
        #expect(await verdict(entry) == .review("Solo cambian sus skills de agentes"))
        #expect(await Worktrees.remove(SpaceItem(.worktrees, title: "feat", owner: "app", paths: [entry.path], action: .worktree(repository: entry.repository))) == nil)
        #expect(!Disk.exists(entry.path))
    }

    @Test func readsRenames() {
        #expect(Worktrees.changes(in: "R  new.txt\0old.txt\0 M a b.txt\0!! dist/\0?? c\0") == ["new.txt", "a b.txt", "c"])
    }
}

struct SpaceCleanerTests {
    @Test func trashCanBeUndone() async throws {
        let box = try Sandbox()
        let path = try box.write("Downloads/old.dmg", "content")
        let outcome = await box.cleaner.clean(SpaceItem(.installers, title: "old.dmg", owner: "Descargas", paths: [path], action: .trash, verdict: .review("")))
        #expect(outcome.problem == nil && !Disk.exists(path))
        let record = try #require(box.cleaner.history.load().first)
        #expect(record.freed == 0)
        #expect(box.cleaner.restore(record) == nil)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "content")
        #expect(box.cleaner.history.load().isEmpty)
    }

    @Test func whatStaysCannotBeForced() async throws {
        let box = try Sandbox()
        let path = try box.write("Library/Caches/tool/a")
        let outcome = await box.cleaner.clean(SpaceItem(.appCaches, title: "tool", owner: "Apps", paths: [path], action: .delete, verdict: .keep("Está abierta")))
        #expect(outcome.problem == "Está abierta" && Disk.exists(path))
    }

    @Test func aWorktreeCountsWhatIsInsideOnce() {
        func item(_ kind: SpaceKind, _ path: String, _ checkout: String, _ size: Int64) -> SpaceItem {
            SpaceItem(kind, title: path, owner: "", paths: [path], action: .delete, size: DiskSize(used: size, freed: size), checkout: checkout)
        }
        let items = [item(.nodeModules, "/w/a/node_modules", "/w/a", 5), item(.worktrees, "/w/a", "/w/a", 9), item(.nodeModules, "/w/ab/node_modules", "/w/ab", 2)]
        #expect(items.freed == 11)
        let prune = SpaceItem(.packageCaches, title: "Store", owner: "", paths: [], action: .command("pnpm", []))
        #expect(SpaceItem.inOrder([prune] + items).last?.id == prune.id)
    }
}

struct SpaceCommandTests {
    @Test func readsOptions() throws {
        let options = try SpaceCommand.Options(["borrar", "--solo", "logs,worktrees", "--si"])
        #expect(options.verb == .clean && options.kinds == [.logs, .worktrees] && options.isSure)
        #expect(throws: SpaceCommand.Problem.self) { try SpaceCommand.Options(["borrar", "--solo"]) }
        #expect(throws: SpaceCommand.Problem.self) { try SpaceCommand.Options(["--solo", "todo"]) }
        #expect(throws: SpaceCommand.Problem.self) { try SpaceCommand.Options(["--en", "/no/existe"]) }
        #expect(try !SpaceCommand.Options(["borrar"]).isSure)
    }

    @Test func namesCannotMoveTheCursor() {
        #expect(SpaceTerminal.fit("a\u{1B}[2J", 8) == "a?[2J   ")
        #expect(SpaceTerminal.fit("largo de verdad", 6) == "largo…")
    }

    @Test(arguments: [("1.5GB (40%)", 1_500_000_000), ("0B", 0), ("12kB", 12000)] as [(String, Int64)])
    func readsDockerSizes(text: String, bytes: Int64) { #expect(MachineScan.dockerBytes(text) == bytes) }
}

struct SpaceMapTests {
    @Test func findsRepeatedFilesButNotClones() async throws {
        let box = try Sandbox()
        let content = String(repeating: "x", count: 11_000_000)
        let first = try box.write("a/one.bin", content)
        try box.write("b/two.bin", content)
        try box.write("b/other.bin", String(repeating: "y", count: 11_000_000))
        try #require(clonefile(first, box.home + "/a/clone.bin", 0) == 0)
        let map = await SpaceMap.scan(box.home)
        #expect(map.files.count == 4)
        let repeated = await SpaceMap.repeated(map.files)
        #expect(repeated.count == 1 && repeated.first?.count == 3)
        #expect(map.root.size >= 33_000_000 && map.root.size < 34_000_000)
    }
}

struct TreemapTests {
    @Test func fillsTheAreaWithoutOverlaps() {
        let area = CGRect(x: 0, y: 0, width: 600, height: 400)
        let places = TreemapLayout.squares([60, 60, 40, 30, 20, 10, 5], in: area)
        #expect(abs(places.reduce(0) { $0 + $1.width * $1.height } - 240_000) < 1)
        for (index, place) in places.enumerated() {
            #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(place))
            for other in places.dropFirst(index + 1) { #expect(place.insetBy(dx: 0.01, dy: 0.01).intersection(other.insetBy(dx: 0.01, dy: 0.01)).isEmpty) }
        }
        #expect(TreemapLayout.squares([0, 0], in: area).count == 2)
    }
}

struct DecisionTests {
    @Test func onlyWhatASessionRanCounts() {
        let transcript = Data("""
        {"type":"user","message":{"content":[{"type":"tool_result","content":"/h/Worktrees/app/listed"}]},"timestamp":"2026-12-20T10:00:00.000Z"}
        {"type":"assistant","message":{"content":[{"type":"tool_use","input":{"command":"cd ~/Worktrees/app/feat && ls"}}]},"timestamp":"2026-12-20T11:00:00.000Z"}
        {"type":"assistant","message":{"content":[{"type":"tool_use","input":{"command":"cd /h/Worktrees/app/feat-two/src"}}]},"timestamp":"2026-12-20T12:00:00.000Z"}
        """.utf8)
        let found = AgentSessions.touches(in: transcript, of: ["/h/Worktrees/app/listed", "/h/Worktrees/app/feat", "/h/Worktrees/app/feat-two"], home: "/h")
        #expect(Set(found.keys) == ["/h/Worktrees/app/feat", "/h/Worktrees/app/feat-two"])
        #expect(found["/h/Worktrees/app/feat"] == (try? Date("2026-12-20T11:00:00Z", strategy: .iso8601)))
    }

    @Test func aBusySessionKeepsItsWorktree() async throws {
        let box = try Sandbox()
        let entry = try await box.repository()
        let old = Date.now.addingTimeInterval(-30 * 86400)
        var open = OpenFolders()
        open.sessions = [AgentSession(id: "a", name: "Pagos", pid: 1, folder: "/", isBusy: true, updated: .now, touched: [entry.path: .now])]
        #expect(await Worktrees.verdict(entry, open: open, lastUsed: old) == .keep("La sesión «Pagos» trabaja ahí"))
        open.sessions = [AgentSession(id: "a", name: "Pagos", pid: 1, folder: "/", isBusy: false, updated: .now, touched: [entry.path: .now])]
        guard case .review = await Worktrees.verdict(entry, open: open, lastUsed: old) else { Issue.record("An open session has to be reviewed"); return }
    }

    @Test func aPlanNeverPicksWhatOnlyAPersonCanDecide() {
        func item(_ kind: SpaceKind, _ name: String, _ size: Int64, _ verdict: SpaceItem.Verdict) -> SpaceItem {
            SpaceItem(kind, title: name, owner: "", paths: ["/" + name], action: .delete, verdict: verdict, size: DiskSize(used: size, freed: size))
        }
        let items = [item(.worktrees, "w", 90_000_000, .review("")), item(.models, "m", 90_000_000, .review("")), item(.rustTargets, "open", 50_000_000, .review("En uso ahora por node")),
                     item(.rustTargets, "quiet", 30_000_000, .review("Trabajaste ahí ayer")), item(.logs, "logs", 2_000_000, .ready)]
        #expect(SpacePlan.pick(items, toFree: 1_000_000).map(\.title) == ["logs"])
        #expect(SpacePlan.pick(items, toFree: 20_000_000).map(\.title) == ["logs", "quiet"])
        #expect(SpacePlan.pick(items, toFree: 1_000_000_000).map(\.title) == ["logs", "quiet", "open"])
    }

    @Test func readsAPlan() throws {
        #expect(try SpaceCommand.Options(["plan", "50", "--profundo"]).goal == 50_000_000_000)
        #expect(throws: SpaceCommand.Problem.self) { try SpaceCommand.Options(["plan", "mucho"]) }
    }
}

extension DecisionTests {
    @Test func askingAboutAWorktreeIsNotWorkingInIt() {
        let transcript = Data(#"{"type":"assistant","message":{"content":[{"type":"tool_use","input":{"command":"espacio detalle ~/Worktrees/app/feat"}}]},"timestamp":"2026-12-20T11:00:00.000Z"}"#.utf8)
        #expect(AgentSessions.touches(in: transcript, of: ["/h/Worktrees/app/feat"], home: "/h").isEmpty)
    }
}

struct SpaceMemoryTests {
    @Test func whatWasDeletedIsMeasuredAgain() {
        func item(_ kind: SpaceKind, _ path: String, _ checkout: String) -> SpaceItem { SpaceItem(kind, title: "", owner: "", paths: [path], action: .delete, checkout: checkout) }
        let worktree = item(.worktrees, "/w", "/w"), inside = item(.rustTargets, "/w/target", "/w"), other = item(.rustTargets, "/x/target", "/x")
        let memory = SpaceMemory(items: Dictionary(uniqueKeysWithValues: [worktree, inside, other].map { ($0.id, $0) }))
        #expect(Set(memory.forgetting(inside).items.keys) == [worktree.id, other.id])
        #expect(Set(memory.forgetting(worktree).items.keys) == [other.id])
    }

    @Test func whatWasFoundCanBeReadLater() throws {
        let item = SpaceItem(.worktrees, title: "feat", owner: "app", paths: ["/w"], action: .worktree(repository: "/r"), verdict: .keep("En uso"), size: DiskSize(used: 5, freed: 3))
        let memory = SpaceMemory(items: [item.id: item], small: ["x"])
        let read = try JSONDecoder().decode(SpaceMemory.self, from: JSONEncoder().encode(memory))
        #expect(read.items == memory.items && read.small == ["x"])
    }
}

struct CacheUseTests {
    private let commands = """
    /h/Library/Caches/ms-playwright/chromium-1234/Chrome --headless
    /h/.rustup/toolchains/stable/bin/rustc --crate-name app
    /usr/bin/java org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.1
    """

    @Test func aCacheInUseIsNotReady() {
        #expect(MachineScan.cacheUse("/h/Library/Caches/ms-playwright", commands: commands) != nil)
        #expect(MachineScan.cacheUse("/h/.cargo/registry/src", commands: commands) == "Rust está compilando")
        #expect(MachineScan.cacheUse("/h/.gradle/caches", commands: commands) == "Gradle está prendido")
        #expect(MachineScan.cacheUse("/h/Library/Caches/Homebrew", commands: commands) == nil)
        #expect(MachineScan.cacheUse("/h/Library/Caches/org.swift.swiftpm", commands: commands) == nil)
    }
}

struct BuildInUseTests {
    private func process(_ command: String, folder: String = "/") -> ProcessEntry {
        ProcessEntry(pid: 77, parent: 1, started: .now, memory: 0, program: String(command.prefix { $0 != " " }), command: command, folder: folder)
    }

    private func use(_ process: ProcessEntry) -> String? { OpenFolders.breaking("/h/app/target", checkout: "/h/app", processes: [process]) }

    @Test func aBuildKeepsItsFolder() {
        #expect(use(process("/x/bin/rustc --crate-name app", folder: "/h/app/crates/a")) == "Se está compilando ahí")
        #expect(use(process("/h/app/target/debug/server --port 1")) == "Algo está corriendo desde ahí")
        #expect(use(process("/x/tool --out /h/app/target")) == "La usa tool")
        #expect(use(process("/x/bin/rustc", folder: "/h/app-two")) == nil)
        #expect(use(process("/bin/zsh", folder: "/h/app")) == nil)
        #expect(use(process("/x/tool /h/app/target-old/a")) == nil)
    }

    @Test func aBuildThatStartedLaterStopsTheCleaning() async throws {
        let box = try Sandbox()
        _ = try await box.repository()
        let tool = try box.write("app/node_modules/tool/run", "#!/bin/sh\nsleep 30\n")
        let running = Process()
        running.executableURL = URL(filePath: "/bin/sh")
        running.arguments = [tool]
        try running.run()
        defer { running.terminate() }
        let item = SpaceItem(.nodeModules, title: "node_modules", owner: "app", paths: [box.home + "/app/node_modules"], action: .delete, checkout: box.home + "/app")
        #expect(await box.cleaner.clean(item).problem != nil)
        #expect(Disk.exists(tool))
    }
}
