import Foundation

/// The same plan on each of one person's Macs. The server keeps it encrypted.
final class PlanSync {
    /// The last plan this Mac and the server agreed on, to know who changed what.
    nonisolated struct Base: Codable, Equatable, Sendable {
        var version = 0
        var plan = MacPlan()
    }

    nonisolated struct Remote: Decodable, Sendable {
        let version: Int
        /// Missing when this Mac already has that version.
        let plan: String?
    }

    private let file: PlanFile
    private let url: URL
    private var isRunning = false

    init(file: PlanFile = .standard) {
        self.file = file
        url = file.url.deletingLastPathComponent().appending(path: "bloqueo-base.json")
    }

    /// Takes what changed elsewhere and sends what changed here. Without
    /// connection nothing is lost: the next one does it.
    func sync(_ api: API, now: Date = .now) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        // Another Mac can write between reading and sending.
        for _ in 0 ..< 3 {
            do {
                let base = load()
                let remote: Remote = try await api.get("block-plan", ["version": "\(base.version)"])
                var agreed = base
                if remote.version != base.version {
                    guard let text = remote.plan else { return }
                    agreed = try Base(version: remote.version, plan: JSONDecoder().decode(MacPlan.self, from: Data(text.utf8)))
                }
                let mine = try file.load()
                let merged = Self.merged(base: base.plan, mine: mine, theirs: agreed.plan)
                let allowed = MacLock.tightened(from: mine, to: merged, at: now)
                if allowed != mine { try file.save(allowed, now: now) }
                // Something blocked here would open: it waits for its schedule to end.
                guard allowed == merged else { return }
                if merged != agreed.plan {
                    let sent: Remote = try await api.send("PUT", "block-plan", ["base": .int(agreed.version), "plan": .string(Self.text(merged))])
                    agreed = Base(version: sent.version, plan: merged)
                }
                if agreed != base { try save(agreed) }
                return
            } catch APIError.rejected(status: 409, message: _) {
                continue
            } catch { return }
        }
    }

    /// Group by group: what only one side changed wins, and what both changed
    /// stays as it is here.
    nonisolated static func merged(base: MacPlan, mine: MacPlan, theirs: MacPlan) -> MacPlan {
        func table(_ plan: MacPlan) -> [UUID: MacGroup] { Dictionary(plan.groups.map { ($0.id, $0) }) { a, _ in a } }
        let base = table(base), own = table(mine), other = table(theirs)
        let order = theirs.groups.map(\.id) + mine.groups.map(\.id).filter { other[$0] == nil }
        let groups = order.compactMap { id -> MacGroup? in own[id] == base[id] ? other[id] : own[id] }
        return MacPlan(groups: groups, blocksAdult: mine.blocksAdult || theirs.blocksAdult)
    }

    nonisolated private static func text(_ plan: MacPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(plan), as: UTF8.self)
    }

    private func load() -> Base { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Base.self, from: $0) } ?? Base() }

    private func save(_ base: Base) throws {
        try JSONEncoder().encode(base).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
