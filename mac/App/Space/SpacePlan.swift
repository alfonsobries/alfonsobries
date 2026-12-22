import Foundation

/// Picks what to delete to get some space back, starting with what costs less.
nonisolated enum SpacePlan {
    /// How much it hurts to delete something. `nil` when only a person can say.
    static func cost(_ item: SpaceItem, now: Date = .now) -> Int? {
        guard item.canChoose, item.freed >= 1_000_000 else { return nil }
        if item.isReady { return 0 }
        let isFresh = item.lastUsed.map { now.timeIntervalSince($0) < 86400 } ?? false
        switch item.kind.section {
        // It is made again, but somebody will wait for it.
        case .projects: return item.note?.contains("ahora") == true || item.note?.contains("sesión") == true ? 3 : isFresh ? 2 : 1
        case .tools: return [.derivedData, .packageCaches, .deviceSupport].contains(item.kind) ? (isFresh ? 2 : 1) : item.kind == .simulatorRuntimes ? 2 : nil
        case .mac: return item.kind == .appCaches ? 2 : nil
        case .worktrees, .apps, .files: return nil
        }
    }

    static func pick(_ items: some Collection<SpaceItem>, toFree goal: Int64) -> [SpaceItem] {
        let candidates = items.compactMap { item in cost(item).map { (item, $0) } }.sorted { a, b in
            a.1 != b.1 ? a.1 < b.1 : (a.0.freed, b.0.id) > (b.0.freed, a.0.id)
        }
        var picked: [SpaceItem] = [], total: Int64 = 0
        for (item, _) in candidates where total < goal {
            picked.append(item)
            total += item.freed
        }
        return picked
    }
}

/// Everything that helps to decide about one worktree.
nonisolated struct WorktreeDetail: Encodable, Sendable {
    struct PullRequest: Codable, Sendable { let number: Int; let state: String; let title: String; let url: String }
    struct Session: Encodable, Sendable { let name: String; let isBusy: Bool; let lastTouched: Date }

    let path: String, branch: String?, lastCommit: String, lastCommitDate: Date?
    /// Commits that are only on this Mac.
    let unpushed: Int
    let changes: [String]
    let pullRequest: PullRequest?
    let sessions: [Session]
    let lastSessionTitle: String?

    static func read(_ item: SpaceItem) async -> WorktreeDetail? {
        guard item.kind == .worktrees, let path = item.path else { return nil }
        async let log = Shell.run("git", ["log", "-1", "--format=%s%n%cI"], in: path)
        async let ahead = Shell.run("git", ["rev-list", "--count", "HEAD", "--not", "--remotes"], in: path)
        async let status = Shell.run("git", ["status", "--porcelain", "-z", "--untracked-files=all"], in: path)
        async let sessions = AgentSessions.read(touching: [path])
        async let branch = Shell.run("git", ["branch", "--show-current"], in: path)
        let name = await branch.output.trimmingCharacters(in: .whitespacesAndNewlines).orNil
        var pull: PullRequest?
        if let name {
            let result = await Shell.run("gh", ["pr", "list", "--head", name, "--state", "all", "--limit", "1", "--json", "number,state,title,url"], in: path, seconds: 20)
            pull = (try? JSONDecoder().decode([PullRequest].self, from: Data(result.output.utf8)))?.first
        }
        let commit = await log.output.split(separator: "\n").map(String.init)
        return await WorktreeDetail(path: path, branch: name, lastCommit: commit.first ?? "", lastCommitDate: commit.last.flatMap { try? Date($0, strategy: .iso8601) },
                                    unpushed: Int(ahead.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0, changes: Worktrees.changes(in: status.output), pullRequest: pull,
                                    sessions: sessions.compactMap { session in session.touched[path].map { Session(name: session.name, isBusy: session.isBusy, lastTouched: $0) } },
                                    lastSessionTitle: AgentSessions.lastTitle(in: path)?.title)
    }
}
