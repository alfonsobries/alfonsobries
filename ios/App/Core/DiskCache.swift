import Foundation

/// The last answer of every screen, kept so the app opens full without a
/// connection. An entry that can't be read counts as missing.
nonisolated struct DiskCache: Sendable {
    private let folder: URL

    /// Application Support belongs to every app on a Mac, so there it has its own folder.
    private static var root: URL {
        #if os(macOS)
        URL.applicationSupportDirectory.appending(path: "com.alfonsobries.mac/cache", directoryHint: .isDirectory)
        #else
        URL.applicationSupportDirectory.appending(path: "cache", directoryHint: .isDirectory)
        #endif
    }

    init(name: String) {
        folder = Self.root.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func read<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func write(_ value: some Encodable, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: file(key))
    }

    static func clearAll() {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ key: String) -> URL {
        folder.appending(path: key.replacingOccurrences(of: "/", with: "_") + ".json")
    }
}
