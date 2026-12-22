import Foundation

/// Sites and apps of this Mac with their schedule.
nonisolated struct MacGroup: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var sites: [String] = []
    /// Bundle identifiers.
    var apps: [String] = []
    var schedule = BlockSchedule()

    var isEmpty: Bool { sites.isEmpty && apps.isEmpty }
}

nonisolated struct MacPlan: Codable, Equatable, Sendable {
    var groups: [MacGroup] = []
    /// The catalogue of adult sites, at every hour and apart from the groups. Once
    /// on it stays on.
    var blocksAdult = false

    init(groups: [MacGroup] = [], blocksAdult: Bool = false) {
        self.groups = groups
        self.blocksAdult = blocksAdult
    }

    /// A plan from before the catalogue doesn't mention it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        groups = try container.decode([MacGroup].self, forKey: .groups)
        blocksAdult = try container.decodeIfPresent(Bool.self, forKey: .blocksAdult) ?? false
    }

    func blockedGroups(at now: Date) -> [MacGroup] {
        groups.filter { !$0.isEmpty && $0.schedule.isBlocked(at: now) }
    }
}

/// While a group is blocked nothing on this Mac may loosen it: only time the other
/// parent gives opens something before its schedule does.
nonisolated enum MacLock {
    static func isLocked(_ group: MacGroup, at now: Date) -> Bool { !group.isEmpty && group.schedule.isBlocked(at: now) }

    /// The first group a change would loosen, if any. Adding to one is fine.
    static func loosened(from old: MacPlan, to new: MacPlan, at now: Date) -> MacGroup? { allLoosened(from: old, to: new, at: now).first }

    /// The change without what would loosen something: those groups stay as they were.
    static func tightened(from old: MacPlan, to new: MacPlan, at now: Date) -> MacPlan {
        var plan = new
        for group in allLoosened(from: old, to: new, at: now) {
            if let index = plan.groups.firstIndex(where: { $0.id == group.id }) { plan.groups[index] = group } else { plan.groups.append(group) }
        }
        return plan
    }

    private static func allLoosened(from old: MacPlan, to new: MacPlan, at now: Date) -> [MacGroup] {
        old.groups.filter { before in
            guard isLocked(before, at: now) else { return false }
            guard let after = new.groups.first(where: { $0.id == before.id }) else { return true }
            return !Set(before.sites).isSubset(of: after.sites) || !Set(before.apps).isSubset(of: after.apps)
                || before.schedule.rules != after.schedule.rules || before.schedule.breaks != after.schedule.breaks || !isLocked(after, at: now)
        }
    }
}

/// The plan as a file only this user can read. The app and the command line
/// both go through here, so a change from either shows in the other.
nonisolated struct PlanFile: Sendable {
    let url: URL

    static let standard = PlanFile(url: .applicationSupportDirectory.appending(path: "com.alfonsobries.mac/bloqueo.json"))

    enum Failure: LocalizedError {
        case unreadable, locked(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: "No se pudo leer lo que tenías guardado en Bloqueo."
            case let .locked(name): "\"\(name)\" está bloqueado. Hasta que termine solo se le puede agregar."
            }
        }
    }

    /// An unreadable file is an error, never an empty plan that would replace it.
    func load() throws -> MacPlan {
        guard FileManager.default.fileExists(atPath: url.path) else { return MacPlan() }
        guard let data = try? Data(contentsOf: url), let plan = try? JSONDecoder().decode(MacPlan.self, from: data) else { throw Failure.unreadable }
        return plan
    }

    /// The app and the command line both end here, so neither can loosen what is blocked.
    func save(_ plan: MacPlan, now: Date = .now) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var plan = plan
        if let before = try? load() {
            if let group = MacLock.loosened(from: before, to: plan, at: now) { throw Failure.locked(group.name) }
            if before.blocksAdult { plan.blocksAdult = true }
        }
        try JSONEncoder().encode(plan).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    var changedAt: Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}

/// Groups written by hand or by a script, to load without configuring anything.
nonisolated struct PlanImport: Decodable, Sendable {
    struct Group: Decodable, Sendable {
        struct Rule: Decodable, Sendable {
            let name: String?
            /// 0 is Monday; every day when missing.
            let days: [Int]?
            let start: String
            let end: String
        }

        struct Break: Decodable, Sendable {
            let start: String
            let length: Int
        }

        let name: String
        let sites: [String]?
        let apps: [String]?
        let rules: [Rule]?
        let breaks: [Break]?
    }

    let groups: [Group]

    enum Failure: LocalizedError {
        case unreadable, time(String), days(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: "El archivo no tiene el formato esperado."
            case let .time(text): "\"\(text)\" no es una hora. Usa 24 horas, como 09:30."
            case let .days(name): "Los días de \"\(name)\" van de 0 (lunes) a 6 (domingo)."
            }
        }
    }

    static func read(_ data: Data) throws -> PlanImport {
        guard let read = try? JSONDecoder().decode(PlanImport.self, from: data), !read.groups.isEmpty else { throw Failure.unreadable }
        return read
    }

    /// A group with the same name takes what the file says and keeps the rest.
    func merged(into plan: MacPlan) throws -> MacPlan {
        var plan = plan
        for incoming in groups {
            let index = plan.groups.firstIndex { $0.name.localizedCaseInsensitiveCompare(incoming.name) == .orderedSame }
            var group = index.map { plan.groups[$0] } ?? MacGroup(name: incoming.name)
            if let sites = incoming.sites { group.sites = Sites.parse(sites.joined(separator: "\n")) }
            if let apps = incoming.apps { group.apps = apps }
            if let rules = incoming.rules {
                group.schedule.rules = try rules.map { rule in
                    let days = Set(rule.days ?? Array(0 ..< 7))
                    guard !days.isEmpty, days.isSubset(of: Set(0 ..< 7)) else { throw Failure.days(incoming.name) }
                    return try BlockSchedule.Rule(name: rule.name ?? incoming.name, kind: .daily, days: days, start: Self.minutes(rule.start), end: Self.minutes(rule.end))
                }
            }
            if let breaks = incoming.breaks {
                group.schedule.breaks = try breaks.map { try BlockSchedule.Break(start: Self.minutes($0.start), length: $0.length) }
            }
            if let index { plan.groups[index] = group } else { plan.groups.append(group) }
        }
        return plan
    }

    static func minutes(_ text: String) throws -> Int {
        let parts = text.split(separator: ":").map { Int($0) }
        guard parts.count == 2, let hour = parts[0], let minute = parts[1], (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { throw Failure.time(text) }
        return hour * 60 + minute
    }
}
