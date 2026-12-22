import Foundation

/// A Claude Code session that is open on this Mac, and the folders it worked in.
/// Most start in the main checkout and work in worktrees from there, so its own
/// folder says little: what tells is where its commands went.
nonisolated struct AgentSession: Sendable, Equatable {
    let id: String
    let name: String
    let pid: Int32
    let folder: String
    let isBusy: Bool
    let updated: Date
    /// When it last ran something in each checkout.
    var touched: [String: Date] = [:]
}

nonisolated enum AgentSessions {
    private struct File: Decodable { let pid: Int32; let sessionId: String; let cwd: String?; let name: String?; let status: String?; let updatedAt: Double? }

    /// Those whose process is still alive.
    static func alive(home: String = NSHomeDirectory()) -> [AgentSession] {
        let folder = home + "/.claude/sessions"
        return (Disk.entries(of: folder) ?? []).filter { $0.name.hasSuffix(".json") }.compactMap { entry in
            guard let data = FileManager.default.contents(atPath: folder + "/" + entry.name), let file = try? JSONDecoder().decode(File.self, from: data), kill(file.pid, 0) == 0 || errno == EPERM else { return nil }
            return AgentSession(id: file.sessionId, name: file.name ?? "Sin nombre", pid: file.pid, folder: file.cwd ?? "", isBusy: file.status != "idle", updated: file.updatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? entry.modified)
        }
    }

    /// The open sessions with which of these checkouts each one touched.
    @concurrent static func read(touching checkouts: [String], home: String = NSHomeDirectory()) async -> [AgentSession] {
        let base = home + "/.claude/projects"
        let projects = (Disk.entries(of: base) ?? []).filter { $0.kind == .folder }.map { base + "/" + $0.name }
        return await alive(home: home).concurrently(4) { session in
            var session = session
            for project in projects {
                let transcript = "\(project)/\(session.id).jsonl"
                guard Disk.exists(transcript) else { continue }
                merge(touches(in: tail(transcript, 24 << 20), of: checkouts, home: home), into: &session)
                let agents = "\(project)/\(session.id)/subagents"
                for agent in Disk.entries(of: agents) ?? [] where agent.name.hasSuffix(".jsonl") && agent.modified > Date.now.addingTimeInterval(-3 * 86400) {
                    merge(touches(in: tail(agents + "/" + agent.name, 4 << 20), of: checkouts, home: home), into: &session)
                }
            }
            return session
        }
    }

    private static func merge(_ found: [String: Date], into session: inout AgentSession) { session.touched.merge(found, uniquingKeysWith: max) }

    /// Transcripts reach hundreds of megabytes and only the end is recent.
    private static func tail(_ path: String, _ size: UInt64) -> Data {
        guard let file = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? file.close() }
        let end = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: end > size ? end - size : 0)
        return (try? file.readToEnd()) ?? Data()
    }

    /// Only what the session ran counts. A path in an answer, such as a list of
    /// every worktree, doesn't mean anyone works there.
    static func touches(in transcript: Data, of checkouts: [String], home: String) -> [String: Date] {
        // The same folder is written with ~, with $HOME or whole.
        let names = checkouts.map { ($0, Array(($0.hasPrefix(home + "/") ? String($0.dropFirst(home.count)) : $0).utf8)) }
        // Asking about a worktree, or cleaning it, isn't working in it.
        let asking = ["espacio detalle", "espacio borrar", "--espacio", "--elegir", "memoria detalle", "memoria cerrar", "--memoria"].map { Array($0.utf8) }
        let call = Array("\"type\":\"tool_use\"".utf8), stamp = Array("\"timestamp\":\"".utf8)
        var found: [String: Date] = [:]
        transcript.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            func find(_ text: [UInt8], from: Int, to: Int) -> Int? {
                guard to > from, let at = memmem(start + from, to - from, text, text.count) else { return nil }
                return UnsafeRawPointer(at) - start
            }
            var line = 0
            while line < bytes.count {
                let end = memchr(start + line, 10, bytes.count - line).map { UnsafeRawPointer($0) - start } ?? bytes.count
                defer { line = end + 1 }
                guard find(call, from: line, to: end) != nil, !asking.contains(where: { find($0, from: line, to: end) != nil }) else { continue }
                var date: Date?
                for (checkout, name) in names {
                    var from = line
                    while let at = find(name, from: from, to: end) {
                        let next = at + name.count
                        from = next
                        // "feat" isn't "feat-two".
                        if next < end, let after = Unicode.Scalar(UInt32(bytes[next])), after.properties.isAlphabetic || "0123456789-_.".unicodeScalars.contains(after) { continue }
                        if date == nil, let mark = find(stamp, from: line, to: end) {
                            let text = String(decoding: bytes[(mark + stamp.count) ..< min(end, mark + stamp.count + 24)], as: UTF8.self)
                            date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
                        }
                        if let date { found[checkout] = max(found[checkout] ?? date, date) }
                        break
                    }
                }
            }
        }
        return found
    }

    /// The title of the last session that started in a folder, open or not.
    static func lastTitle(in folder: String) -> (title: String, date: Date)? {
        let project = NSHomeDirectory() + "/.claude/projects/" + folder.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        guard let last = (Disk.entries(of: project) ?? []).filter({ $0.name.hasSuffix(".jsonl") }).max(by: { $0.modified < $1.modified }) else { return nil }
        let lines = tail(project + "/" + last.name, 4 << 20).split(separator: 10)
        nonisolated struct Title: Decodable { let aiTitle: String }
        let title = lines.last { $0.starts(with: Data("{\"type\":\"ai-title\"".utf8)) }.flatMap { try? JSONDecoder().decode(Title.self, from: $0) }
        return title.map { ($0.aiTitle, last.modified) }
    }
}

/// The last search. The window opens with it, and measuring is what takes long:
/// with its sizes, a question about what is there and who uses it takes seconds.
nonisolated struct SpaceMemory: Codable, Sendable {
    var date = Date.now
    var items: [String: SpaceItem] = [:]
    /// What was too small to list, so it isn't measured again.
    var small: Set<String> = []

    static let url = URL.applicationSupportDirectory.appending(path: "com.alfonsobries.mac/espacio-busqueda.json")

    static func load() -> SpaceMemory? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SpaceMemory.self, from: $0) } }

    /// What was deleted is measured again if it comes back.
    func forgetting(_ item: SpaceItem) -> SpaceMemory {
        var memory = self
        memory.items = items.filter { $0.key != item.id && !(item.kind == .worktrees && $0.value.checkout == item.path) }
        return memory
    }

    func write() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }

    /// Joins what was measured now with what is known of the rest.
    static func save(_ items: some Collection<SpaceItem>, small: Set<String>, isWhole: Bool) {
        var memory = isWhole ? SpaceMemory() : load() ?? SpaceMemory()
        for item in items { memory.items[item.id] = item }
        memory.small = isWhole ? small : memory.small.union(small)
        memory.write()
    }
}
