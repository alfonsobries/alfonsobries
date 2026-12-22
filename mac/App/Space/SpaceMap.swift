import CryptoKit
import Foundation
import Synchronization

/// One folder or file of the map. Small things are added up in their folder.
nonisolated struct SpaceNode: Identifiable, Sendable {
    let path: String
    let isFolder: Bool
    let size: Int64
    let modified: Date
    var children: [SpaceNode] = []

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    func find(_ path: String) -> SpaceNode? {
        if path == self.path { return self }
        return children.first { path == $0.path || path.hasPrefix($0.path + "/") }?.find(path)
    }

    /// Without what was just deleted, so the map doesn't have to be read again.
    func removing(_ gone: Set<String>) -> SpaceNode? {
        if gone.contains(path) { return nil }
        let left = children.compactMap { $0.removing(gone) }
        let lost = children.reduce(0) { $0 + $1.size } - left.reduce(0) { $0 + $1.size }
        return SpaceNode(path: path, isFolder: isFolder, size: size - lost, modified: modified, children: left)
    }
}

nonisolated struct BigFile: Identifiable, Equatable, Sendable {
    let path: String
    let size: Int64
    let modified: Date
    let cloneID: UInt64
    let fileID: UInt64

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

nonisolated struct SpaceMap: Sendable {
    let root: SpaceNode
    /// Personal files, without what lives in the Library or in a repository's own data.
    let files: [BigFile]
    let unreadable: Int

    /// Blocks shared by clones or links count only the first time they are seen.
    private final class Seen: Sendable {
        private let shards = (0 ..< 64).map { _ in Shard() }
        private final class Shard: Sendable { let ids = Mutex<Set<UInt64>>([]) }
        func isNew(_ id: UInt64) -> Bool { shards[Int(id % 64)].ids.withLock { $0.insert(id).inserted } }
    }

    private struct Part: Sendable { var node: SpaceNode; var files: [BigFile]; var unreadable: Int }
    private static let smallest: Int64 = 20_000_000
    private static let bigFile: Int64 = 10_000_000
    private static let packages: Set = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "imovielibrary", "xcarchive", "framework", "bundle"]

    static func scan(_ root: String = NSHomeDirectory(), progress: @escaping @Sendable (Int) -> Void = { _ in }) async -> SpaceMap {
        let count = Atomic<Int>(0)
        let part = await scan(root, depth: 0, collects: true, clones: Seen(), links: Seen()) { added in
            let total = count.add(added, ordering: .relaxed).newValue
            if total / 50000 != (total - added) / 50000 { progress(total) }
        }
        return SpaceMap(root: part.node, files: part.files.sorted { $0.size > $1.size }, unreadable: part.unreadable)
    }

    @concurrent private static func scan(_ path: String, depth: Int, collects: Bool, clones: Seen, links: Seen, count: @escaping @Sendable (Int) -> Void) async -> Part {
        guard !Task.isCancelled, let entries = Disk.entries(of: path) else { return Part(node: SpaceNode(path: path, isFolder: true, size: 0, modified: .distantPast), files: [], unreadable: 1) }
        count(entries.count)
        var part = Part(node: SpaceNode(path: path, isFolder: true, size: 0, modified: .distantPast), files: [], unreadable: 0)
        var size: Int64 = 0, modified = Date.distantPast, children: [SpaceNode] = [], folders: [String] = []
        for entry in entries {
            let place = path + "/" + entry.name
            if entry.kind == .folder {
                // Cloud drives download what is only listed, and other disks aren't this one.
                if place != NSHomeDirectory() + "/Library/CloudStorage" { folders.append(place) }
                continue
            }
            modified = max(modified, entry.modified)
            if entry.links > 1, !links.isNew(entry.fileID) { continue }
            let isFirst = entry.clones <= 1 || entry.cloneID == 0 || clones.isNew(entry.cloneID)
            let own = isFirst ? entry.allocated : entry.exclusive
            size += own
            if own >= smallest { children.append(SpaceNode(path: place, isFolder: false, size: own, modified: entry.modified)) }
            if collects, entry.kind == .file, entry.allocated >= bigFile {
                part.files.append(BigFile(path: place, size: entry.allocated, modified: entry.modified, cloneID: entry.clones > 1 ? entry.cloneID : 0, fileID: entry.fileID))
            }
        }

        @Sendable func isPersonal(_ folder: String) -> Bool {
            let name = (folder as NSString).lastPathComponent
            return collects && !name.hasPrefix(".") && !packages.contains((name as NSString).pathExtension.lowercased()) && !["node_modules", "vendor", "Pods", "build", "target", "DerivedData"].contains(name)
                && folder != NSHomeDirectory() + "/Library" && folder != NSHomeDirectory() + "/Worktrees"
        }
        // Splitting deeper only makes more tasks than there are cores.
        let parts = depth < 4 ? await folders.concurrently(depth == 0 ? 4 : 2) { await scan($0, depth: depth + 1, collects: isPersonal($0), clones: clones, links: links, count: count) } : []
        if depth >= 4 {
            for folder in folders {
                let below = await scan(folder, depth: depth + 1, collects: isPersonal(folder), clones: clones, links: links, count: count)
                merge(below)
            }
        }
        for below in parts { merge(below) }

        func merge(_ below: Part) {
            size += below.node.size
            modified = max(modified, below.node.modified)
            part.files += below.files
            part.unreadable += below.unreadable
            if below.node.size >= smallest { children.append(below.node) }
        }
        part.node = SpaceNode(path: path, isFolder: true, size: size, modified: modified, children: children.sorted { $0.size > $1.size })
        return part
    }

    /// Files with the same content, the oldest first. Clones already share their blocks.
    static func repeated(_ files: [BigFile]) async -> [[BigFile]] {
        let sameSize: [[BigFile]] = Array(Dictionary(grouping: files, by: \.size).values)
        let candidates: [BigFile] = sameSize.filter { group in
            // Clones and links are one file already.
            let own = Set(group.map { file in file.cloneID == 0 ? file.fileID : file.cloneID })
            return own.count > 1
        }.flatMap { $0 }

        let hashes: [(BigFile, Data?)] = await candidates.concurrently(4) { file in (file, hash(file.path)) }
        var equal: [Data: [BigFile]] = [:]
        for (file, hash) in hashes { if let hash { equal[hash, default: []].append(file) } }

        func wasted(_ group: [BigFile]) -> Int64 { group[0].size * Int64(group.count - 1) }
        let groups: [[BigFile]] = equal.values.filter { $0.count > 1 }.map { group in group.sorted { $0.modified < $1.modified } }
        return groups.sorted { wasted($0) > wasted($1) }
    }

    private static func hash(_ path: String) -> Data? {
        guard !Task.isCancelled, let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var sum = SHA256()
        do {
            // At the end of the file there is no more data.
            while try autoreleasepool(invoking: {
                guard let data = try file.read(upToCount: 4 << 20), !data.isEmpty else { return false }
                sum.update(data: data)
                return true
            }) {}
            return Data(sum.finalize())
        } catch { return nil }
    }
}
