import Foundation

/// Runs the tools each cleanup belongs to. The app doesn't start from a
/// terminal, so it looks for them where they are usually installed.
nonisolated enum Shell {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let problem: String
        var isGood: Bool { status == 0 }
    }

    static let folders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        + [".local/bin", ".cargo/bin", ".bun/bin", "Library/pnpm", ".orbstack/bin"].map { NSHomeDirectory() + "/" + $0 }

    static func find(_ tool: String) -> String? {
        folders.lazy.map { $0 + "/" + tool }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @concurrent static func run(_ tool: String, _ arguments: [String], in folder: String? = nil, input: String? = nil, seconds: Double = 60) async -> Result {
        guard let path = tool.hasPrefix("/") ? tool : find(tool) else { return Result(status: 127, output: "", problem: "No está instalado \(tool).") }
        return await withCheckedContinuation { done in
            // Waiting blocks a thread, and those of Swift are few.
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: wait(path, arguments, folder, input, seconds)) }
        }
    }

    private static func wait(_ path: String, _ arguments: [String], _ folder: String?, _ input: String?, _ seconds: Double) -> Result {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = URL(filePath: folder) }
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["PATH"] = folders.joined(separator: ":")
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["LC_ALL"] = "en_US.UTF-8"
        process.environment = environment

        // Files and not pipes: a tool that writes a lot can't get stuck.
        let base = FileManager.default.temporaryDirectory.appending(path: "espacio-\(UUID().uuidString)")
        let out = base.appendingPathExtension("out"), err = base.appendingPathExtension("err"), given = base.appendingPathExtension("in")
        defer { for file in [out, err, given] { try? FileManager.default.removeItem(at: file) } }
        for file in [out, err] { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        process.standardOutput = try? FileHandle(forWritingTo: out)
        process.standardError = try? FileHandle(forWritingTo: err)
        if let input, (try? Data(input.utf8).write(to: given)) != nil { process.standardInput = try? FileHandle(forReadingFrom: given) } else { process.standardInput = FileHandle.nullDevice }

        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return Result(status: 126, output: "", problem: error.localizedDescription) }
        if ended.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
            return Result(status: 124, output: "", problem: "\((path as NSString).lastPathComponent) tardó demasiado.")
        }
        func text(_ file: URL) -> String { (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        return Result(status: process.terminationStatus, output: text(out), problem: text(err).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

extension Collection where Element: Sendable {
    /// Every element at the same time, a few at once.
    nonisolated func concurrently<T: Sendable>(_ limit: Int = 8, _ work: @escaping @Sendable (Element) async -> T) async -> [T] {
        await withTaskGroup(of: (Int, T).self) { group in
            var results: [(Int, T)] = []
            var waiting = enumerated().makeIterator()
            func start() {
                guard let (index, element) = waiting.next() else { return }
                group.addTask { (index, await work(element)) }
            }
            for _ in 0 ..< limit { start() }
            while let result = await group.next() {
                results.append(result)
                start()
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
