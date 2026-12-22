import Darwin
import Foundation

/// How much a file or folder takes, and how much deleting it gives back. They
/// differ when files share their blocks: pnpm and Bun clone or link every
/// package from their store, so a `node_modules` can free almost nothing.
nonisolated struct DiskSize: Codable, Equatable, Sendable {
    var used: Int64 = 0
    var freed: Int64 = 0
    var files = 0
    /// Folders nobody let this app read. Their content isn't in the total.
    var unreadable = 0
    var modified = Date.distantPast

    /// Whether most of it stays on the disk after deleting it.
    var isShared: Bool { used > 50_000_000 && freed < used / 2 }

    static func + (a: DiskSize, b: DiskSize) -> DiskSize {
        DiskSize(used: a.used + b.used, freed: a.freed + b.freed, files: a.files + b.files, unreadable: a.unreadable + b.unreadable, modified: max(a.modified, b.modified))
    }
}

nonisolated struct DiskEntry: Sendable {
    enum Kind: Sendable { case file, folder, other }

    let name: String
    let kind: Kind
    let device: Int32
    let fileID: UInt64
    let modified: Date
    let links: UInt32
    let allocated: Int64
    /// What only this file holds, without what it shares with its clones.
    let exclusive: Int64
    let cloneID: UInt64
    let clones: UInt32
}

nonisolated enum Disk {
    /// The entries of a folder with their sizes, in as few calls as the system
    /// allows. `nil` when it can't be read.
    static func entries(of path: String) -> [DiskEntry]? {
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }

        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(bitPattern: ATTR_CMN_NAME) | attrgroup_t(bitPattern: ATTR_CMN_DEVID) | attrgroup_t(bitPattern: ATTR_CMN_OBJTYPE)
            | attrgroup_t(bitPattern: ATTR_CMN_MODTIME) | attrgroup_t(bitPattern: ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        wanted.fileattr = attrgroup_t(bitPattern: ATTR_FILE_LINKCOUNT) | attrgroup_t(bitPattern: ATTR_FILE_ALLOCSIZE)
        wanted.forkattr = attrgroup_t(bitPattern: ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(bitPattern: ATTR_CMNEXT_CLONEID) | attrgroup_t(bitPattern: ATTR_CMNEXT_CLONE_REFCNT)

        let size = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        var found: [DiskEntry] = []
        while true {
            let count = getattrlistbulk(folder, &wanted, buffer, size, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count == 0 { return found }
            guard count > 0 else { return found.isEmpty ? nil : found }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0 ..< count {
                found.append(read(entry))
                entry += Int(entry.loadUnaligned(as: UInt32.self))
            }
        }
    }

    /// Attributes come in the order of their bits, only those in the returned set.
    private static func read(_ entry: UnsafeRawPointer) -> DiskEntry {
        var at = entry + 4
        func next<T: BitwiseCopyable>(_: T.Type) -> T {
            defer { at += MemoryLayout<T>.size }
            return at.loadUnaligned(as: T.self)
        }
        let returned = next(attribute_set_t.self)
        func has(_ bit: Int32, in group: attrgroup_t) -> Bool { group & attrgroup_t(bitPattern: bit) != 0 }

        var name = ""
        if has(ATTR_CMN_NAME, in: returned.commonattr) {
            let start = at
            let reference = next(attrreference_t.self)
            name = String(cString: (start + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
        }
        let device = has(ATTR_CMN_DEVID, in: returned.commonattr) ? next(Int32.self) : 0
        let type = has(ATTR_CMN_OBJTYPE, in: returned.commonattr) ? next(UInt32.self) : 0
        let modified = has(ATTR_CMN_MODTIME, in: returned.commonattr) ? next(timespec.self).tv_sec : 0
        let id = has(ATTR_CMN_FILEID, in: returned.commonattr) ? next(UInt64.self) : 0
        let links = has(ATTR_FILE_LINKCOUNT, in: returned.fileattr) ? next(UInt32.self) : 1
        let allocated = has(ATTR_FILE_ALLOCSIZE, in: returned.fileattr) ? next(Int64.self) : 0
        let exclusive = has(ATTR_CMNEXT_PRIVATESIZE, in: returned.forkattr) ? next(Int64.self) : allocated
        let cloneID = has(ATTR_CMNEXT_CLONEID, in: returned.forkattr) ? next(UInt64.self) : 0
        let clones = has(ATTR_CMNEXT_CLONE_REFCNT, in: returned.forkattr) ? next(UInt32.self) : 1
        let kind: DiskEntry.Kind = type == VDIR.rawValue ? .folder : type == VREG.rawValue ? .file : .other
        return DiskEntry(name: name, kind: kind, device: device, fileID: id, modified: Date(timeIntervalSince1970: TimeInterval(modified)),
                         links: links, allocated: allocated, exclusive: exclusive, cloneID: cloneID, clones: clones)
    }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    static func modified(_ path: String) -> Date? {
        var info = stat()
        return lstat(path, &info) == 0 ? Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)) : nil
    }

    /// Free as the system counts it: what an app can take right now.
    static func space() -> (free: Int64, total: Int64) {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        let values = try? URL(filePath: NSHomeDirectory()).resourceValues(forKeys: keys)
        return (values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeTotalCapacity ?? 0))
    }

    /// What is really unused, without what macOS can purge on its own.
    static func unused() -> Int64 {
        var info = statfs()
        return statfs(NSHomeDirectory(), &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : 0
    }
}

/// Adds up a folder. A block shared by several files counts once, and counts as
/// freed only when every file that holds it is inside.
nonisolated struct DiskMeter {
    private struct Shared {
        var seen: UInt32 = 0
        let holders: UInt32
        let size: Int64
        /// The clones it belongs to: a linked file can be one too.
        var clone: LinkedFile?
    }

    private struct LinkedFile: Hashable { let device: Int32; let id: UInt64 }

    private var size = DiskSize()
    private var links: [LinkedFile: Shared] = [:]
    private var clones: [LinkedFile: Shared] = [:]

    static func measure(_ path: String) -> DiskSize { measure([path]) }

    static func measure(_ paths: [String]) -> DiskSize {
        var meter = DiskMeter()
        for path in paths { meter.add(path) }
        return meter.total
    }

    /// A folder and some of what is inside, reading everything once.
    static func measure(_ root: String, parts: [String]) -> (whole: DiskSize, parts: [String: DiskSize]) {
        var whole = DiskMeter(), meters: [DiskMeter] = parts.map { _ in DiskMeter() }
        let starts = Dictionary(uniqueKeysWithValues: parts.enumerated().map { ($1, $0) })
        var pending: [(String, Int?)] = [(root, nil)]
        let device = device(of: root)
        while let (folder, part) = pending.popLast() {
            if Task.isCancelled { break }
            guard let entries = Disk.entries(of: folder) else {
                whole.size.unreadable += 1
                if let part { meters[part].size.unreadable += 1 }
                continue
            }
            for entry in entries where entry.device == device {
                if entry.kind == .folder {
                    let path = folder + "/" + entry.name
                    pending.append((path, part ?? starts[path]))
                } else {
                    whole.add(entry)
                    if let part { meters[part].add(entry) }
                }
            }
        }
        return (whole.total, Dictionary(uniqueKeysWithValues: zip(parts, meters.map(\.total))))
    }

    private mutating func add(_ path: String) {
        if Disk.isFolder(path) { return walk(path) }
        // A single file is read through its folder, which gives the same attributes.
        let url = URL(filePath: path)
        guard let entry = Disk.entries(of: url.deletingLastPathComponent().path)?.first(where: { $0.name == url.lastPathComponent }) else { return }
        add(entry)
    }

    private mutating func walk(_ root: String) {
        var pending = [root]
        let device = Self.device(of: root)
        while let folder = pending.popLast() {
            if Task.isCancelled { return }
            guard let entries = Disk.entries(of: folder) else { size.unreadable += 1; continue }
            for entry in entries where entry.device == device {
                if entry.kind == .folder { pending.append(folder + "/" + entry.name) } else { add(entry) }
            }
        }
    }

    private static func device(of path: String) -> Int32 {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_dev : 0
    }

    private mutating func add(_ entry: DiskEntry) {
        size.files += 1
        size.modified = max(size.modified, entry.modified)
        let isCloned = entry.clones > 1 && entry.cloneID != 0
        let shared = isCloned ? max(0, entry.allocated - entry.exclusive) : 0
        let set = LinkedFile(device: entry.device, id: entry.cloneID)
        if entry.links > 1 {
            let key = LinkedFile(device: entry.device, id: entry.fileID)
            if links[key] == nil {
                size.used += entry.allocated - (isCloned && clones[set] != nil ? shared : 0)
                links[key] = Shared(holders: entry.links, size: entry.allocated - shared, clone: isCloned ? set : nil)
                if isCloned, clones[set] == nil { clones[set] = Shared(holders: entry.clones, size: shared) }
            }
            links[key]?.seen += 1
        } else if isCloned {
            size.used += entry.exclusive + (clones[set] == nil ? shared : 0)
            size.freed += entry.exclusive
            clones[set, default: Shared(holders: entry.clones, size: shared)].seen += 1
        } else {
            size.used += entry.allocated
            size.freed += entry.allocated
        }
    }

    private var total: DiskSize {
        var total = size
        var clones = clones
        for file in links.values where file.seen >= file.holders {
            total.freed += file.size
            if let set = file.clone { clones[set]?.seen += 1 }
        }
        for set in clones.values where set.seen >= set.holders { total.freed += set.size }
        return total
    }
}
