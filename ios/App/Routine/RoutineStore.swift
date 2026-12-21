import Foundation

/// A routine and its days, the same on every device of this person. Changes
/// are kept here first and sent when there is a connection.
@Observable
final class RoutineStore {
    private(set) var routine: Routine
    private(set) var days: [String: RoutineDay]
    private(set) var stats: RoutineStats
    var problem: String?

    /// Told after every change, whether made here or on another device.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var unsent: Set<String>
    @ObservationIgnored private var isSending = false
    private let api: API
    private let cache: DiskCache
    private let path: String

    nonisolated private struct Kept: Codable {
        var routine: Routine
        var days: [String: RoutineDay]
        var unsent: Set<String>
    }

    nonisolated private struct Remote: Decodable, Sendable {
        let settings: Routine?
        let days: [RoutineDay]
    }

    init(name: String, standard: Routine, api: API, cache: DiskCache) {
        self.api = api
        self.cache = cache
        path = "routines/\(name)"
        let kept = cache.read(Kept.self, path)
        routine = kept?.routine ?? standard
        days = kept?.days ?? [:]
        unsent = kept?.unsent ?? []
        stats = RoutineStats(kept?.days ?? [:], now: .now)
    }

    func today(_ now: Date = .now) -> RoutineDay? { days[Routine.key(now)] }
    func phase(at now: Date) -> Routine.Phase { routine.phase(at: now, today(now)) }

    func refresh() async {
        await send()
        guard let remote: Remote = try? await api.get(path) else { return }
        if let settings = remote.settings { routine = settings }
        var fresh = Dictionary(remote.days.map { ($0.day, $0) }) { $1 }
        for key in unsent { fresh[key] = days[key] }
        if fresh != days { days = fresh }
        keep()
    }

    /// Changes today. A day already answered stays as it is.
    func change(_ now: Date = .now, _ edit: (inout RoutineDay) -> Void) {
        let key = Routine.key(now)
        var day = days[key] ?? RoutineDay(day: key)
        guard day.outcome == nil else { return }
        edit(&day)
        days[key] = day
        unsent.insert(key)
        keep()
        Task { await send() }
    }

    func answer(_ outcome: RoutineDay.Outcome, reason: String? = nil, now: Date = .now) {
        change(now) {
            $0.outcome = outcome
            $0.reason = reason
            $0.isSeen = true
            $0.finishedAt = now
        }
    }

    func startNow(_ now: Date = .now) {
        let parts = Routine.calendar().dateComponents([.hour, .minute], from: now)
        change(now) {
            $0.startMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            $0.startedAt = now
            $0.isSeen = true
        }
    }

    func save(_ routine: Routine) async {
        let before = self.routine
        self.routine = routine
        do {
            try await api.perform("PUT", path, [
                "weekdays": .array(routine.weekdays.sorted().map(JSON.int)), "morning": .int(routine.morning), "start": .int(routine.start),
                "length": .int(routine.length), "warnings": .array(routine.warnings.map(JSON.int)),
                "phrases": routine.phrases.map { .array($0.map(JSON.string)) } ?? .null, "emergency": JSON(routine.emergency),
            ])
            keep()
        } catch {
            self.routine = before
            problem = error.localizedDescription
        }
    }

    private func send() async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        for key in unsent.sorted() {
            guard let day = days[key] else { continue }
            let body: [String: JSON] = [
                "start_minutes": JSON(day.startMinutes), "is_seen": .bool(day.isSeen), "started_at": JSON(day.startedAt?.ISO8601Format()),
                "outcome": JSON(day.outcome?.rawValue), "reason": JSON(day.reason), "finished_at": JSON(day.finishedAt?.ISO8601Format()),
            ]
            guard let stored: RoutineDay = try? await api.send("PUT", "\(path)/days/\(key)", body) else { return }
            // It may have changed again while it was on its way.
            guard days[key] == day else { continue }
            days[key] = stored
            unsent.remove(key)
        }
        keep()
    }

    private func keep() {
        stats = RoutineStats(days, now: .now)
        cache.write(Kept(routine: routine, days: days, unsent: unsent), path)
        changed()
    }
}
