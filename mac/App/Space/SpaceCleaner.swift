import AppKit
import Foundation

nonisolated struct SpaceRecord: Codable, Identifiable, Sendable {
    struct Moved: Codable, Equatable, Sendable { let from: String; let to: String }

    var id = UUID()
    var date = Date.now
    let kind: SpaceKind
    let title: String
    let owner: String
    let path: String?
    let freed: Int64
    /// Where the Trash put each file, to bring them back.
    var trashed: [Moved] = []
}

/// What was cleaned on this Mac, one line each.
nonisolated struct SpaceHistory: Sendable {
    var url = URL.applicationSupportDirectory.appending(path: "com.alfonsobries.mac/espacio-historial.jsonl")

    func load() -> [SpaceRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(SpaceRecord.self, from: Data($0.utf8)) }
    }

    func add(_ record: SpaceRecord) throws {
        let line = try JSONEncoder().encode(record) + Data("\n".utf8)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: line)
    }

    func replace(_ records: [SpaceRecord]) throws {
        let data = try records.reduce(into: Data()) { $0 += try JSONEncoder().encode($1) + Data("\n".utf8) }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Deletes one by one, looking again at each just before.
nonisolated struct SpaceCleaner: Sendable {
    var shield = SpaceShield()
    var history = SpaceHistory()
    var forget: @Sendable (SpaceItem) -> Void = { SpaceMemory.load()?.forgetting($0).write() }

    struct Outcome: Sendable {
        let item: SpaceItem
        var problem: String?
        var trashed: [SpaceRecord.Moved] = []
    }

    @concurrent func clean(_ item: SpaceItem) async -> Outcome {
        var outcome = Outcome(item: item)
        outcome.problem = await perform(item, moved: &outcome.trashed)
        if outcome.problem == nil { forget(item) }
        if outcome.problem == nil || !outcome.trashed.isEmpty {
            let freed = item.goesToTrash ? 0 : item.freed
            try? history.add(SpaceRecord(kind: item.kind, title: item.title, owner: item.owner, path: item.path, freed: freed, trashed: outcome.trashed))
        }
        return outcome
    }

    private func perform(_ item: SpaceItem, moved: inout [SpaceRecord.Moved]) async -> String? {
        guard item.canChoose else { return item.note }
        // It may have been found days ago.
        if let use = await MachineScan.use(of: item) { return use }
        if item.action != .emptyTrash {
            for path in item.paths { if let refusal = shield.refusal(path, action: item.action) { return refusal } }
        }
        switch item.action {
        case .delete:
            if let problem = await stillDisposable(item) { return problem }
            // The last thing before deleting: a build can start at any moment.
            if item.kind.section == .projects || item.kind == .derivedData {
                let processes = ProcessTable.read()
                for path in item.paths { if let use = OpenFolders.breaking(path, checkout: item.checkout, processes: processes) { return use } }
            }
            return Self.delete(item.paths)
        case .trash:
            for path in item.paths {
                var place: NSURL?
                do {
                    try FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &place)
                    if let to = place?.path { moved.append(.init(from: path, to: to)) }
                } catch {
                    // Those from the App Store belong to the system: macOS asks for the password.
                    guard item.kind == .apps, let to = try? await NSWorkspace.shared.recycle([URL(filePath: path)]).values.first?.path else { return error.localizedDescription }
                    moved.append(.init(from: path, to: to))
                }
            }
            return nil
        case let .worktree(repository):
            guard let path = item.path else { return "No es un worktree." }
            var open = await OpenFolders.read()
            open.sessions = await AgentSessions.read(touching: [path])
            guard let entry = await Worktrees.list(of: repository).first(where: { $0.path == path }) else { return "git ya no lo tiene en su lista." }
            if case let .keep(why) = await Worktrees.verdict(entry, open: open, lastUsed: nil) { return why }
            return await Worktrees.remove(item)
        case let .command(tool, arguments):
            let result = await Shell.run(tool, arguments, in: shield.home, seconds: 900)
            return result.isGood ? nil : result.problem.isEmpty ? "\(tool) no pudo terminar." : result.problem
        case .emptyTrash:
            let bin = shield.home + "/.Trash/"
            return Self.delete(item.paths.filter { $0.hasPrefix(bin) && !$0.dropFirst(bin.count).contains("/") && Disk.exists($0) })
        }
    }

    /// Something may have been committed inside since it was found.
    private func stillDisposable(_ item: SpaceItem) async -> String? {
        guard item.kind.section == .projects, let path = item.path, let folder = item.checkout else { return nil }
        let parent = (path as NSString).deletingLastPathComponent
        let siblings = Set((Disk.entries(of: parent) ?? []).map(\.name))
        guard let match = ProjectScan.match((path as NSString).lastPathComponent, in: parent, siblings: siblings) else { return "Ya no es lo que era." }
        let checkout = Checkout(path: folder, isRepository: Disk.exists(folder + "/.git"))
        return await ProjectScan.disposable([match], in: checkout).isEmpty ? "git guarda archivos de adentro." : nil
    }

    private static func delete(_ paths: [String]) -> String? {
        var problem: String?
        for path in paths {
            do { try FileManager.default.removeItem(atPath: path) } catch { problem = problem ?? error.localizedDescription }
        }
        return problem
    }

    /// Puts back what is still in the Trash, never over something else.
    func restore(_ record: SpaceRecord) -> String? {
        for file in record.trashed {
            guard Disk.exists(file.to) else { return "Ya no está en la Papelera." }
            guard !Disk.exists(file.from) else { return "Ya hay otra cosa en \(SpaceText.path(file.from))." }
        }
        do {
            for file in record.trashed {
                try FileManager.default.createDirectory(atPath: (file.from as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try FileManager.default.moveItem(atPath: file.to, toPath: file.from)
            }
            try history.replace(history.load().filter { $0.id != record.id })
            return nil
        } catch { return error.localizedDescription }
    }
}
