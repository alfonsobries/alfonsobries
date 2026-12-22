import Foundation

nonisolated enum SpaceEvent: Sendable {
    case found(SpaceItem)
    /// It has nothing to give back.
    case gone(String)
    case ended
}

/// Looks everywhere at once and tells what it finds as it finds it.
nonisolated enum SpaceScan {
    static func run(roots: [String], kinds: Set<SpaceKind> = Set(SpaceKind.allCases), includesMac: Bool = true, measures: Bool = true) -> AsyncStream<SpaceEvent> {
        // Without measuring, it answers with the sizes it already knew.
        let known = measures ? nil : SpaceMemory.load()?.sizes ?? [:]
        return AsyncStream { stream in
            let task = Task.detached(priority: .userInitiated) {
                let open = await OpenFolders.read()
                await withTaskGroup(of: Void.self) { group in
                    if kinds.contains(where: { $0.section == .projects || $0 == .worktrees }) {
                        group.addTask { await projects(roots, kinds: kinds, open: open, known: known, tell: { stream.yield($0) }) }
                    }
                    if includesMac {
                        if kinds.contains(where: { $0.section == .tools || $0.section == .mac }) {
                            for source in MachineScan.sources(open: open) {
                                group.addTask { await measure(source().filter { kinds.contains($0.kind) }, known: known, tell: { stream.yield($0) }) }
                            }
                        }
                        if kinds.contains(.apps) { group.addTask { await measure(MachineScan.apps(), known: known, tell: { stream.yield($0) }) } }
                    }
                }
                stream.yield(.ended)
                stream.finish()
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    private static func projects(_ roots: [String], kinds: Set<SpaceKind>, open: OpenFolders, known sizes: [String: DiskSize]?, tell: @escaping @Sendable (SpaceEvent) -> Void) async {
        var known: Set<String> = []
        var pending = roots.flatMap { ProjectScan.checkouts(in: $0) }.filter { known.insert($0.path).inserted }
        // git says where the worktrees are, even those outside these folders.
        let repositories = pending.filter { $0.isRepository && Disk.isFolder($0.path + "/.git") }
        let worktrees = await repositories.concurrently { await Worktrees.list(of: $0.path) }.flatMap(\.self).filter { Disk.isFolder($0.path) }
        pending += worktrees.map { Checkout(path: $0.path, isRepository: true) }.filter { known.insert($0.path).inserted }

        var open = open
        open.sessions = await AgentSessions.read(touching: pending.map(\.path))
        let users = open
        let copies = Dictionary(uniqueKeysWithValues: worktrees.map { ($0.path, $0) })
        while !pending.isEmpty, !Task.isCancelled {
            let nested = await pending.concurrently(8) { checkout -> [Checkout] in
                if Task.isCancelled { return [] }
                let (found, nested) = ProjectScan.walk(checkout)
                let items = await ProjectScan.disposable(found.filter { kinds.contains($0.kind) }, in: checkout).map { ProjectScan.item($0, in: checkout, open: users) }
                guard kinds.contains(.worktrees), let entry = copies[checkout.path] else {
                    await measure(items, known: sizes, limit: 3, tell: tell)
                    return nested
                }
                var worktree = await Worktrees.item(entry, open: users)
                if let sizes {
                    for var item in items + [worktree] {
                        item.size = sizes[item.id]
                        if item.size != nil || item.kind == .worktrees { tell(.found(item)) }
                    }
                    return nested
                }
                for item in items { tell(.found(item)) }
                tell(.found(worktree))
                let measured = DiskMeter.measure(entry.path, parts: items.compactMap(\.path))
                worktree.size = measured.whole
                tell(.found(worktree))
                for var item in items {
                    item.size = item.path.flatMap { measured.parts[$0] }
                    tell(isWorthwhile(item) ? .found(item) : .gone(item.id))
                }
                return nested
            }
            pending = nested.flatMap(\.self).filter { known.insert($0.path).inserted }
        }
    }

    /// Below a megabyte it is only noise, and so is what stays in the pnpm store.
    private static func isWorthwhile(_ item: SpaceItem) -> Bool { item.freed >= 1_000_000 || item.size?.unreadable ?? 0 > 0 }

    private static func measure(_ items: [SpaceItem], known: [String: DiskSize]?, limit: Int = 4, tell: @escaping @Sendable (SpaceEvent) -> Void) async {
        if let known {
            for var item in items {
                item.size = item.size ?? known[item.id]
                // What it never measured, or was too small to list.
                if item.size != nil || item.paths.isEmpty { tell(.found(item)) }
            }
            return
        }
        for item in items { tell(.found(item)) }
        _ = await items.filter { !$0.paths.isEmpty }.concurrently(limit) { item in
            if Task.isCancelled { return }
            var item = item
            item.size = DiskMeter.measure(item.paths)
            tell(isWorthwhile(item) ? .found(item) : .gone(item.id))
        }
    }
}
