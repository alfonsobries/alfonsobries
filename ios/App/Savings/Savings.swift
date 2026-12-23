import Foundation

/// A calendar day, the same one wherever the phone is.
nonisolated struct Day: Codable, Hashable, Comparable, Sendable {
    let text: String

    init(_ text: String) { self.text = text }

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        text = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    init(from decoder: Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    var month: Substring { text.prefix(7) }

    var date: Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .distantPast }
        // Noon exists on every day, also when the clocks change.
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    static func < (one: Day, other: Day) -> Bool { one.text < other.text }
}

nonisolated struct Savings: Codable, Equatable, Sendable {
    struct Goal: Codable, Equatable, Sendable {
        var name: String
        var total: Double
        var startsOn: Day
        var dueOn: Day
    }

    struct Plan: Codable, Equatable, Sendable {
        let paid: Double
        let target: Double
        let saved: Double
        let remaining: Double
        let savedThisMonth: Double
        let monthsLeft: Int
        let monthly: Double
        let expected: Double
        let pace: Double?
        let projected: Double?
        let hasStarted: Bool
    }

    struct Account: Codable, Hashable, Identifiable, Sendable {
        let id: Int
        var name: String
        var owner: String?
        var balance: Double

        var member: Person.Member? { owner.flatMap(Person.Member.init) }
    }

    struct Entry: Codable, Hashable, Identifiable, Sendable {
        let id: Int
        var accountId: Int
        var amount: Double
        var note: String?
        var happenedOn: Day
    }

    struct Payment: Codable, Equatable, Identifiable, Sendable {
        let id: Int
        let name: String
        let amount: Double
        let method: String?
        let paidOn: Day
        let documents: [Document]
    }

    struct Document: Codable, Hashable, Identifiable, Sendable {
        let id: Int
        let name: String
        let mimeType: String
    }

    struct Point: Equatable, Identifiable, Sendable {
        let day: Day
        let total: Double
        var id: Day { day }
    }

    var goal: Goal?
    var plan: Plan?
    var accounts: [Account]
    var entries: [Entry]
    var payments: [Payment]
    var documents: [Document]

    /// How much of the whole price is covered, paid and saved together.
    var progress: Double {
        guard let goal, let plan, goal.total > 0 else { return 0 }
        return min(1, max(0, (plan.paid + plan.saved) / goal.total))
    }

    /// Which picture of the home to show. The finished one waits for the last peso.
    var stage: Int { progress >= 1 ? 10 : min(9, Int((progress * 10).rounded())) }

    /// What there was at the end of each month with movements, up to today.
    func curve(until today: Day) -> [Point] {
        guard let goal else { return [] }
        let first = min(goal.startsOn, entries.map(\.happenedOn).min() ?? goal.startsOn)
        guard first <= today else { return [] }
        var total = 0.0
        var points: [Point] = []
        for (month, items) in Dictionary(grouping: entries, by: \.happenedOn.month).sorted(by: { $0.key < $1.key }) {
            total += items.reduce(0) { $0 + $1.amount }
            guard let last = Calendar.current.dateInterval(of: .month, for: Day("\(month)-01").date)?.end else { continue }
            points.append(Point(day: min(today, Day(last.addingTimeInterval(-3600))), total: total))
        }
        if points.last?.day != today { points.append(Point(day: today, total: total)) }
        return [Point(day: first, total: 0)] + points.filter { $0.day != first }
    }
}

/// What both have put aside, shared live between their phones.
@Observable
final class SavingsStore {
    private(set) var savings: Savings?
    private(set) var failure: String?
    var problem: String?

    let me: Person.Member
    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    /// Counts the writes, so a read that began before one can't undo it.
    @ObservationIgnored private var writes = 0

    init(api: API, realtime: Realtime, cache: DiskCache, me: Person.Member) {
        self.api = api
        self.cache = cache
        self.me = me
        savings = cache.read(Savings.self, "savings")
        realtime.subscribe("private-savings")
        _ = realtime.listen { [weak self] message in
            if message.event == "savings.changed" { Task { await self?.refresh() } }
        }
    }

    func account(_ id: Int) -> Savings.Account? { savings?.accounts.first { $0.id == id } }
    var myAccount: Savings.Account? { savings?.accounts.first { $0.member == me } ?? savings?.accounts.first }

    func refresh() async {
        let writes = writes
        do {
            let fresh: Savings = try await api.get("savings")
            guard writes == self.writes else { return }
            show(fresh)
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    func saveGoal(_ goal: Savings.Goal) async throws {
        try await write("PUT", "savings/goal", ["name": .string(goal.name), "total": .double(goal.total), "starts_on": .string(goal.startsOn.text), "due_on": .string(goal.dueOn.text)])
    }

    func saveAccount(_ id: Int?, name: String, owner: Person.Member?) async throws {
        try await write(id == nil ? "POST" : "PUT", id.map { "savings/accounts/\($0)" } ?? "savings/accounts", ["name": .string(name), "owner": JSON(owner?.rawValue)])
    }

    func deleteAccount(_ id: Int) async throws { try await write("DELETE", "savings/accounts/\(id)") }

    func saveEntry(_ id: Int?, account: Int, amount: Double, note: String?, on day: Day) async throws {
        try await write(id == nil ? "POST" : "PUT", id.map { "savings/entries/\($0)" } ?? "savings/entries", [
            "account_id": .int(account), "amount": .double(amount), "note": JSON(note), "happened_on": .string(day.text),
        ])
    }

    func deleteEntry(_ id: Int) async throws { try await write("DELETE", "savings/entries/\(id)") }

    /// Brings a receipt to the phone to look at it.
    func download(_ document: Savings.Document) async throws -> URL {
        let data = try await api.data("GET", "savings/documents/\(document.id)")
        let folder = URL.temporaryDirectory.appending(path: "savings-\(document.id)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kind = switch document.mimeType { case "application/pdf": "pdf"; case "image/jpeg": "jpg"; default: "png" }
        let file = folder.appending(path: "\(document.name.replacingOccurrences(of: "/", with: "-")).\(kind)")
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }

    private func write(_ method: String, _ path: String, _ body: [String: JSON] = [:]) async throws {
        writes += 1
        let fresh: Savings = try await api.send(method, path, body)
        writes += 1
        show(fresh)
    }

    private func show(_ fresh: Savings) {
        savings = fresh
        failure = nil
        cache.write(fresh, "savings")
    }
}
