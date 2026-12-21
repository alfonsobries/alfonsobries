import Foundation

/// One site or app somebody asks time for.
nonisolated enum Asked: Codable, Equatable, Sendable {
    case site(String)
    case app(id: String, name: String)

    var name: String {
        switch self {
        case let .site(site): site
        case let .app(_, name): name
        }
    }
}

/// Time asked to the other parent. The API sees the name and the minutes;
/// what it frees stays on this Mac.
@Observable
final class Asks {
    nonisolated enum Status: String, Codable, Sendable { case pending, approved, denied, expired }

    nonisolated struct Ask: Codable, Identifiable, Equatable, Sendable {
        let id: Int
        let about: Asked
        var minutes: Int
        var askedAt: Date
        var status: Status
        var until: Date?

        func isWaiting(at now: Date) -> Bool { status == .pending && now.timeIntervalSince(askedAt) < 2 * 60 * 60 }
        func isFree(at now: Date) -> Bool { status == .approved && (until.map { now < $0 } ?? false) }
    }

    nonisolated private struct Remote: Decodable, Sendable {
        let id: Int
        let status: Status
        let until: Date?
    }

    private(set) var all: [Ask]
    private(set) var isSending = false
    var problem: String?

    private static let key = "blocking-asks"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isRefreshing = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Ask].self, from: $0) } ?? []
    }

    var canAsk: Bool { Session.shared.api != nil && Session.shared.person?.member != nil }
    var partner: String { (Session.shared.person?.member ?? .alfonso).partner.name }

    func isWaiting(at now: Date) -> Bool { all.contains { $0.isWaiting(at: now) } }
    func live(at now: Date) -> [Ask] { all.filter { $0.isWaiting(at: now) || $0.isFree(at: now) } }

    func freeSites(at now: Date) -> Set<String> {
        Set(all.compactMap { if case let .site(site) = $0.about, $0.isFree(at: now) { site } else { nil } })
    }

    func freeApps(at now: Date) -> Set<String> {
        Set(all.compactMap { if case let .app(id, _) = $0.about, $0.isFree(at: now) { id } else { nil } })
    }

    func ask(for about: Asked, minutes: Int) async {
        guard let api = Session.shared.api, !isSending else { return }
        isSending = true
        defer { isSending = false }
        do {
            let remote: Remote = try await api.send("POST", "unlock-requests", ["group": "Mac", "app": .string(String(about.name.prefix(80))), "minutes": .int(minutes)])
            let ask = Ask(id: remote.id, about: about, minutes: minutes, askedAt: .now, status: remote.status, until: remote.until)
            keep(all.filter { $0.id != ask.id } + [ask])
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Reads the answers to what still waits. Returns the ones that came.
    func refresh() async -> [Ask] {
        guard let api = Session.shared.api, !isRefreshing else { return [] }
        isRefreshing = true
        defer { isRefreshing = false }

        var answered: [Ask] = []
        for ask in all where ask.isWaiting(at: .now) {
            guard let remote: Remote = try? await api.get("unlock-requests/\(ask.id)"), remote.status != .pending else { continue }
            var ask = ask
            ask.status = remote.status
            ask.until = remote.until
            answered.append(ask)
        }
        if !answered.isEmpty { keep(all.map { old in answered.first { $0.id == old.id } ?? old }) }
        return answered
    }

    /// Older answers than a day matter to nobody.
    func keep(_ asks: [Ask], now: Date = .now) {
        all = asks.filter { now.timeIntervalSince($0.askedAt) < 24 * 60 * 60 || $0.isFree(at: now) }
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }
}
