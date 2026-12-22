import Foundation

/// A checkout, or a folder with code that git doesn't follow.
nonisolated struct Checkout: Sendable, Hashable {
    let path: String
    let isRepository: Bool

    var name: String { (path as NSString).lastPathComponent }

    /// When it was last worked on: git writes these on every commit, switch or add.
    var lastUsed: Date? {
        guard isRepository else { return Disk.entries(of: path)?.filter { $0.kind == .file }.map(\.modified).max() }
        let git = Worktrees.gitFolder(of: path)
        return [git + "/index", git + "/HEAD", git + "/logs/HEAD"].compactMap(Disk.modified).max()
    }
}

/// Who works where: the folder of every open process.
nonisolated struct OpenFolders: Sendable {
    var folders: [(path: String, process: String)] = []
    var sessions: [AgentSession] = []
    var processes: [ProcessEntry] = []

    static func read() async -> OpenFolders {
        let result = await Shell.run("lsof", ["-a", "-u", NSUserName(), "-d", "cwd", "-Fcn"], seconds: 30)
        var open = OpenFolders(lsof: result.output)
        open.processes = ProcessTable.read()
        return open
    }

    init(lsof: String = "") {
        var process = ""
        for line in lsof.split(separator: "\n") {
            if line.first == "c" { process = String(line.dropFirst()) }
            if line.first == "n" { folders.append((String(line.dropFirst()), process)) }
        }
    }

    /// The open session that touched a checkout last, if it was in the last days.
    func session(in path: String, now: Date = .now) -> (session: AgentSession, touched: Date)? {
        sessions.compactMap { session in session.touched[path].map { (session, $0) } }.filter { now.timeIntervalSince($0.1) < 3 * 86400 }.max { $0.1 < $1.1 }
    }

    /// What would break right now without a folder: something that runs from it or
    /// names it, or a build of its checkout.
    static func breaking(_ path: String, checkout: String?, processes: [ProcessEntry]) -> String? {
        let compilers: Set = ["cargo", "rustc", "xcodebuild", "swift-build", "swift-frontend", "swiftc", "clang", "ld", "ibtoold", "actool", "cargo-nextest", "cargo-llvm-cov"]
        for process in processes where process.pid != getpid() {
            // Asking about a folder names it too.
            if process.command.contains("--espacio") || process.command.contains("espacio ") { continue }
            let isBuild = compilers.contains(process.name) || process.command.contains("gradle-wrapper.jar")
            if let checkout, isBuild, process.folder == checkout || process.folder.hasPrefix(checkout + "/") { return "Se está compilando ahí" }
            if process.program.hasPrefix(path + "/") { return "Algo está corriendo desde ahí" }
            if process.command.contains(path + "/") || process.command.hasSuffix(path) || process.command.contains(path + " ") { return isBuild ? "Se está compilando ahí" : "La usa \(process.name)" }
        }
        return nil
    }

    func process(in path: String) -> String? { folders.first { $0.path == path || $0.path.hasPrefix(path + "/") }?.process }
}

/// Finds what each project can make again.
nonisolated enum ProjectScan {
    static let quietDays = 7.0

    /// Checkouts under a folder. It goes down until it finds them.
    static func checkouts(in root: String, depth: Int = 4) -> [Checkout] {
        guard let entries = Disk.entries(of: root) else { return [] }
        let names = Set(entries.map(\.name))
        if names.contains(".git") { return [Checkout(path: root, isRepository: true)] }
        if !names.isDisjoint(with: manifests) || depth == 0 { return [Checkout(path: root, isRepository: false)] }
        return entries.filter { $0.kind == .folder && !$0.name.hasPrefix(".") && $0.name != "node_modules" }.flatMap { checkouts(in: root + "/" + $0.name, depth: depth - 1) }
    }

    private static let manifests: Set = ["package.json", "composer.json", "Package.swift", "Cargo.toml", "pyproject.toml", "requirements.txt", "go.mod", "Gemfile", "pubspec.yaml",
                                         "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "CMakeLists.txt", "project.yml", "Podfile", "Makefile"]
    /// These are only written by a tool, but git has to be ignoring them.
    private static let generated: Set = [".next", ".nuxt", ".output", ".turbo", ".expo", ".svelte-kit", ".parcel-cache", ".angular", ".astro", ".vite", ".docusaurus", ".cache", ".nyc_output",
                                         "coverage", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", "playwright-report", "test-results", "cdk.out", ".phpunit.cache"]
    private static let output: Set = ["build", "dist", "out", "DerivedData", ".gradle", ".cxx", ".build", ".dart_tool"]

    struct Found: Equatable, Sendable {
        let kind: SpaceKind
        let path: String
        /// Its tool leaves no doubt of what it is, even outside git.
        let isCertain: Bool
    }

    /// What a folder is, by its name and what sits next to it.
    static func match(_ name: String, in folder: String, siblings: Set<String>) -> Found? {
        let path = folder + "/" + name
        func found(_ kind: SpaceKind, certain: Bool = true) -> Found { Found(kind: kind, path: path, isCertain: certain) }
        switch name {
        case "node_modules": return siblings.contains("package.json") ? found(.nodeModules) : nil
        case "vendor": return Disk.exists(path + "/composer/installed.json") ? found(.composerVendor) : nil
        case "Pods": return siblings.contains("Podfile") || siblings.contains("Podfile.lock") ? found(.cocoapods) : nil
        case "target": return siblings.contains("Cargo.toml") ? found(.rustTargets) : nil
        case ".venv", "venv": return Disk.exists(path + "/pyvenv.cfg") ? found(.pythonEnvs) : nil
        case _ where output.contains(name):
            let isBuilt = !siblings.isDisjoint(with: manifests) || siblings.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
            return isBuilt ? found(.buildOutput, certain: false) : nil
        case _ where generated.contains(name): return found(.caches, certain: false)
        default: return nil
        }
    }

    /// What is heavy in a checkout, and the checkouts inside it.
    static func walk(_ checkout: Checkout) -> (found: [Found], nested: [Checkout]) {
        var found: [Found] = [], nested: [Checkout] = []
        var pending = [checkout.path]
        while let folder = pending.popLast() {
            guard let entries = Disk.entries(of: folder) else { continue }
            let names = Set(entries.map(\.name))
            if folder != checkout.path, names.contains(".git") {
                nested.append(Checkout(path: folder, isRepository: true))
                continue
            }
            for entry in entries where entry.kind == .folder && entry.name != ".git" {
                if let match = match(entry.name, in: folder, siblings: names) { found.append(match) } else { pending.append(folder + "/" + entry.name) }
            }
        }
        return (found, nested)
    }

    /// Leaves out what git follows, and what only looks generated and git doesn't ignore.
    static func disposable(_ found: [Found], in checkout: Checkout) async -> [Found] {
        guard checkout.isRepository, !found.isEmpty else { return found.filter(\.isCertain) }
        func relative(_ item: Found) -> String { String(item.path.dropFirst(checkout.path.count + 1)) }
        let paths = found.map(relative)
        let ignored = await Shell.run("git", ["check-ignore", "-z", "--stdin"], in: checkout.path, input: paths.joined(separator: "\0") + "\0")
        // It answers 1 when none is ignored.
        guard ignored.status <= 1 else { return [] }
        let ignoredPaths = Set(ignored.output.split(separator: "\0").map(String.init))
        let followed = await Shell.run("git", ["--literal-pathspecs", "ls-files", "-z", "--"] + paths, in: checkout.path)
        guard followed.isGood else { return [] }
        let followedPaths = followed.output.split(separator: "\0")
        return found.filter { item in
            let path = relative(item)
            return (item.isCertain || ignoredPaths.contains(path)) && !followedPaths.contains { $0.hasPrefix(path + "/") }
        }
    }

    static func item(_ found: Found, in checkout: Checkout, open: OpenFolders, now: Date = .now) -> SpaceItem {
        let used = checkout.lastUsed
        let inside = String(found.path.dropFirst(checkout.path.count + 1))
        let use = OpenFolders.breaking(found.path, checkout: checkout.path, processes: open.processes)
        return SpaceItem(found.kind, title: inside, owner: checkout.name, paths: [found.path], action: .delete, verdict: use.map { .keep($0) } ?? verdict(lastUsed: used, process: open.process(in: checkout.path), session: open.session(in: checkout.path, now: now)?.session.name, now: now), lastUsed: used, checkout: checkout.path)
    }

    static func verdict(lastUsed: Date?, process: String?, session: String? = nil, now: Date = .now) -> SpaceItem.Verdict {
        if let process { return .review("En uso ahora por \(process)") }
        if let session { return .review("La sesión «\(session)» trabaja ahí") }
        guard let lastUsed else { return .review("No se sabe cuándo se usó") }
        return now.timeIntervalSince(lastUsed) < quietDays * 86400 ? .review("Trabajaste ahí \(SpaceText.age(lastUsed, now: now))") : .ready
    }
}
