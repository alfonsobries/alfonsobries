import Foundation

/// A public catalogue of adult sites that renews itself. The last good copy
/// stays in force when the new one can't be downloaded or looks broken.
@Observable
final class AdultList {
    private(set) var sites: Set<String> = []
    private(set) var updatedAt: Date?
    private(set) var hasFailed = false

    @ObservationIgnored private var triedAt: Date?
    @ObservationIgnored private var isBusy = false
    private let file: URL
    private let sources: [URL]
    private let session: URLSession

    /// HaGeZi's NSFW list, renewed several times a day, and a mirror of it.
    nonisolated static let sources = [
        URL(string: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/nsfw-onlydomains.txt")!,
        URL(string: "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/nsfw-onlydomains.txt")!,
    ]
    /// Far under its real size; anything smaller is an error page or half a list.
    nonisolated static let minimum = 50_000
    static let age: TimeInterval = 8 * 3600
    static let retry: TimeInterval = 10 * 60

    init(
        file: URL = .applicationSupportDirectory.appending(path: "com.alfonsobries.mac/adultos.txt"),
        sources: [URL] = AdultList.sources, session: URLSession = .shared
    ) {
        self.file = file
        self.sources = sources
        self.session = session
    }

    /// Called every second; it only works when there is something to do.
    func keep(at now: Date) {
        guard !isBusy else { return }
        if let updatedAt, now.timeIntervalSince(updatedAt) < Self.age { return }
        if let triedAt, now.timeIntervalSince(triedAt) < Self.retry { return }
        isBusy = true
        triedAt = now
        Task {
            await renew(at: now)
            isBusy = false
        }
    }

    func renew(at now: Date) async {
        if sites.isEmpty, let kept = await Self.read(file) {
            sites = kept.sites
            updatedAt = kept.date
            if now.timeIntervalSince(kept.date) < Self.age { return }
        }
        for source in sources {
            guard let fresh = await Self.download(source, session: session, atLeast: max(Self.minimum, sites.count / 2), to: file) else { continue }
            sites = fresh
            updatedAt = now
            hasFailed = false
            return
        }
        hasFailed = true
    }

    @concurrent private static func read(_ file: URL) async -> (sites: Set<String>, date: Date)? {
        guard let data = try? Data(contentsOf: file),
              let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return nil }
        let sites = parse(data)
        return sites.count >= minimum ? (sites, date) : nil
    }

    @concurrent private static func download(_ source: URL, session: URLSession, atLeast minimum: Int, to file: URL) async -> Set<String>? {
        let request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let sites = parse(data)
        guard sites.count >= minimum else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
        return sites
    }

    /// One domain per line. Much faster than `Sites.parse`, which reads what people paste.
    nonisolated static func parse(_ data: Data) -> Set<String> {
        var sites: Set<String> = []
        sites.reserveCapacity(data.count / 16)
        for line in data.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            guard line.first != UInt8(ascii: "#"), line.contains(UInt8(ascii: ".")), !line.contains(where: { $0 <= 32 || $0 == UInt8(ascii: "<") }) else { continue }
            sites.insert(String(decoding: line, as: UTF8.self))
        }
        return sites
    }
}
