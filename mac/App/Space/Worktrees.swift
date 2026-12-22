import Foundation

/// The copies of a repository that git made to work on several branches at once.
nonisolated enum Worktrees {
    struct Entry: Equatable, Sendable {
        let path: String
        let repository: String
        var branch: String?
    }

    static func gitFolder(of checkout: String) -> String {
        let git = checkout + "/.git"
        guard !Disk.isFolder(git), let text = try? String(contentsOfFile: git, encoding: .utf8), text.hasPrefix("gitdir: ") else { return git }
        let folder = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        return folder.hasPrefix("/") ? folder : URL(filePath: folder, relativeTo: URL(filePath: checkout, directoryHint: .isDirectory)).standardizedFileURL.path
    }

    /// Those git knows, wherever they are. The first one is the repository itself.
    static func list(of repository: String) async -> [Entry] {
        let result = await Shell.run("git", ["worktree", "list", "--porcelain", "-z"], in: repository)
        return parse(result.output)
    }

    static func parse(_ text: String) -> [Entry] {
        var entries: [Entry] = []
        for line in text.split(separator: "\0") {
            if line.hasPrefix("worktree ") { entries.append(Entry(path: String(line.dropFirst(9)), repository: entries.first?.path ?? String(line.dropFirst(9)))) }
            if line.hasPrefix("branch refs/heads/"), !entries.isEmpty { entries[entries.count - 1].branch = String(line.dropFirst(18)) }
        }
        return Array(entries.dropFirst())
    }

    static func item(_ entry: Entry, open: OpenFolders) async -> SpaceItem {
        let used = Checkout(path: entry.path, isRepository: true).lastUsed
        return await SpaceItem(.worktrees, title: entry.branch ?? (entry.path as NSString).lastPathComponent, owner: (entry.repository as NSString).lastPathComponent, paths: [entry.path],
                               action: .worktree(repository: entry.repository), verdict: verdict(entry, open: open, lastUsed: used), lastUsed: used, checkout: entry.path)
    }

    /// Anything that would be lost keeps it, and so does whoever is using it.
    static func verdict(_ entry: Entry, open: OpenFolders, lastUsed: Date?, now: Date = .now) async -> SpaceItem.Verdict {
        let path = entry.path
        if let lock = try? String(contentsOfFile: gitFolder(of: path) + "/locked", encoding: .utf8) {
            // Claude Code locks the one it works in with its process.
            guard let pid = lock.firstMatch(of: /\(pid (\d+)/).flatMap({ Int32($0.1) }) else { return .keep("Lo bloqueaste en git") }
            if kill(pid, 0) == 0 || errno == EPERM { return .keep("Trabaja ahí una sesión de Claude") }
        }
        if let process = open.process(in: path) { return .keep("En uso ahora por \(process)") }
        let session = open.session(in: path, now: now)
        if let session, session.session.isBusy, now.timeIntervalSince(session.touched) < 86400 { return .keep("La sesión «\(session.session.name)» trabaja ahí") }

        let status = await Shell.run("git", ["status", "--porcelain", "-z", "--untracked-files=all", "--ignored=matching"], in: path)
        guard status.isGood else { return .keep("git no lo puede leer") }
        let lines = status.output.split(separator: "\0")
        let changed = changes(in: status.output), changes = changed.count
        let areSkills = !changed.isEmpty && changed.allSatisfy(isAgentSkill)
        if changes > 0, !areSkills { return .keep(changes == 1 ? "Tiene 1 cambio sin guardar" : "Tiene \(changes) cambios sin guardar") }

        let head = await Shell.run("git", ["rev-parse", "HEAD"], in: path)
        guard head.isGood else { return .keep("git no lo puede leer") }
        let commit = head.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let remote = await Shell.run("git", ["for-each-ref", "--count=1", "--contains", commit, "refs/remotes"], in: path)
        guard remote.isGood else { return .keep("git no lo puede leer") }
        if remote.output.isEmpty, await !isMerged(entry, commit: commit) { return .keep("Tiene commits que no están en el remoto") }

        // git doesn't warn about ignored files, and a .env of its own has no other copy.
        for line in lines where line.hasPrefix("!! ") {
            let file = String(line.dropFirst(3)), name = (file as NSString).lastPathComponent
            guard name.hasPrefix(".env") || ["sqlite", "sqlite3", "db", "pem", "key", "p8", "keystore", "jks"].contains((name as NSString).pathExtension) else { continue }
            if !isCopy(path + "/" + file, of: entry.repository + "/" + file) { return .review("Su \(name) es distinto al del proyecto") }
        }
        if areSkills { return .review("Solo cambian sus skills de agentes") }
        if let session { return .review("La sesión «\(session.session.name)» sigue abierta y trabajó ahí \(SpaceText.age(session.touched, now: now))") }
        guard let lastUsed else { return .review("No se sabe cuándo se usó") }
        return now.timeIntervalSince(lastUsed) < ProjectScan.quietDays * 86400 ? .review("Trabajaste ahí \(SpaceText.age(lastUsed, now: now))") : .ready
    }

    /// The files of `git status -z`. A renamed one is followed by its old name.
    static func changes(in status: String) -> [String] {
        var files: [String] = [], isOldName = false
        for line in status.split(separator: "\0") {
            if isOldName { isOldName = false; continue }
            isOldName = line.hasPrefix("R") || line.hasPrefix("C") || line.dropFirst().first == "R"
            if !line.hasPrefix("!! ") { files.append(String(line.dropFirst(3))) }
        }
        return files
    }

    /// Laravel Boost and the like write these again on every install.
    static func isAgentSkill(_ file: String) -> Bool { [".agents/skills/", ".claude/skills/", ".cursor/skills/", ".codex/skills/"].contains { file.hasPrefix($0) || file.contains("/" + $0) } }

    /// A worktree gets its own address and prefixes in its .env. Those aren't lost work.
    static func isCopy(_ file: String, of original: String) -> Bool {
        if FileManager.default.contentsEqual(atPath: file, andPath: original) { return true }
        guard (file as NSString).lastPathComponent.hasPrefix(".env"), let mine = try? String(contentsOfFile: file, encoding: .utf8), let theirs = try? String(contentsOfFile: original, encoding: .utf8) else { return false }
        func values(_ text: String) -> [Substring: Substring] {
            text.split(separator: "\n").reduce(into: [:]) { found, line in
                guard line.first != "#", let equals = line.firstIndex(of: "=") else { return }
                found[line[..<equals]] = line[line.index(after: equals)...]
            }
        }
        let own: Set<Substring> = ["APP_URL", "ASSET_URL", "FRONTEND_URL", "DB_DATABASE", "SESSION_DOMAIN", "SESSION_COOKIE", "SANCTUM_STATEFUL_DOMAINS"]
        let base = values(theirs)
        return values(mine).allSatisfy { key, value in base[key] == value || own.contains(key) || key.hasSuffix("_PREFIX") || key.hasSuffix("_PORT") }
    }

    /// A squash merge leaves the commits out of every remote branch: GitHub knows.
    private static func isMerged(_ entry: Entry, commit: String) async -> Bool {
        guard let branch = entry.branch else { return false }
        let result = await Shell.run("gh", ["pr", "list", "--head", branch, "--state", "merged", "--json", "headRefOid", "--jq", ".[].headRefOid"], in: entry.path, seconds: 20)
        return result.isGood && result.output.split(separator: "\n").contains { $0 == commit }
    }

    static func remove(_ item: SpaceItem) async -> String? {
        guard case let .worktree(repository) = item.action, let path = item.path else { return "No es un worktree." }
        // A lock that got here is from a session that already ended.
        if Disk.exists(gitFolder(of: path) + "/locked") { _ = await Shell.run("git", ["worktree", "unlock", path], in: repository) }
        // Whoever calls just looked at it, so forcing only drops those skills.
        let status = await Shell.run("git", ["status", "--porcelain", "-z", "--untracked-files=all"], in: path)
        let changed = changes(in: status.output)
        guard status.isGood, changed.allSatisfy(isAgentSkill) else { return "Tiene cambios sin guardar" }
        let result = await Shell.run("git", ["worktree", "remove"] + (changed.isEmpty ? [] : ["--force"]) + [path], in: repository, seconds: 900)
        return result.isGood ? nil : result.problem
    }
}
