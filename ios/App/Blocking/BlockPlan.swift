import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// A set of apps with its own schedules, breaks and blocks by hand.
nonisolated struct BlockGroup: Codable, Identifiable {
    var id = UUID()
    var name: String
    var selection = FamilyActivitySelection()
    var schedule = BlockSchedule()

    var hasApps: Bool {
        !(selection.applicationTokens.isEmpty && selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty)
    }

    /// Each group has its own shield, so one can be free while another is blocked.
    var store: ManagedSettingsStore { ManagedSettingsStore(named: .init("bloqueo-\(id.uuidString)")) }

    /// How many schedules the system watches for this group: one per blocked
    /// stretch, and one more for a block or unblock by hand.
    var monitors: Int { (schedule.rules.contains { $0.isOn } ? schedule.blockedWindows.count : 0) + 1 }
}

/// The groups of apps to block, kept in the keychain the app shares with its
/// extensions, and the shields the system puts over them.
nonisolated enum Blocking {
    struct Plan: Codable {
        var groups: [BlockGroup] = []
        /// Apple's own filter of adult sites, at every hour and apart from the groups.
        /// Only on the phone of whoever turned it on, and for good.
        var blocksAdult = false

        init(groups: [BlockGroup] = []) { self.groups = groups }

        private enum CodingKeys: String, CodingKey { case groups, selection, schedule, blocksAdult }

        /// A plan from before groups had one set of apps and one schedule.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            blocksAdult = try container.decodeIfPresent(Bool.self, forKey: .blocksAdult) ?? false
            if let groups = try container.decodeIfPresent([BlockGroup].self, forKey: .groups) {
                self.groups = groups
            } else {
                let selection = try container.decodeIfPresent(FamilyActivitySelection.self, forKey: .selection) ?? FamilyActivitySelection()
                let schedule = try container.decodeIfPresent(BlockSchedule.self, forKey: .schedule) ?? BlockSchedule()
                groups = [BlockGroup(name: "Mis apps", selection: selection, schedule: schedule)]
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(groups, forKey: .groups)
            try container.encode(blocksAdult, forKey: .blocksAdult)
        }

        /// The group whose apps include this one, for the shield.
        func group(for application: ApplicationToken?, category: ActivityCategoryToken? = nil, domain: WebDomainToken? = nil) -> BlockGroup? {
            groups.first { group in
                application.map(group.selection.applicationTokens.contains) == true
                    || category.map(group.selection.categoryTokens.contains) == true
                    || domain.map(group.selection.webDomainTokens.contains) == true
            }
        }
    }

    private static let vaultKey = "blocking-plan"
    /// The system watches at most 20 schedules per app; one stays for the
    /// end of the time the other parent gives.
    static let maximumSchedules = 19
    /// Where the plan before groups put its shield.
    private static var legacyStore: ManagedSettingsStore { ManagedSettingsStore(named: .init("bloqueo")) }

    private static var adultStore: ManagedSettingsStore { ManagedSettingsStore(named: .init("adultos")) }

    static func load() -> Plan {
        Vault.get(vaultKey).flatMap { try? JSONDecoder().decode(Plan.self, from: Data($0.utf8)) } ?? Plan()
    }

    static func save(_ plan: Plan) {
        Vault.set((try? JSONEncoder().encode(plan)).map { String(decoding: $0, as: UTF8.self) }, for: vaultKey)
        shareWithWidgets(plan)
    }

    /// Tells the widgets how the groups are now.
    static func shareWithWidgets(_ plan: Plan = load(), asks: [Unlocks.Ask] = Unlocks.load(), now: Date = .now) {
        #if targetEnvironment(simulator)
        // The simulator can't choose apps, so there every group counts.
        let ready = plan.groups
        #else
        let ready = plan.groups.filter(\.hasApps)
        #endif
        let groups = ready.map { group in
            let mine = asks.filter { $0.group == group.id }
            return BlockBoard.Group(
                id: group.id, name: group.name, schedule: group.schedule,
                givenUntil: mine.filter { $0.isFree(at: now) }.compactMap(\.until).max(),
                waitingUntil: mine.filter { $0.isWaiting(at: now) }.map { $0.askedAt.addingTimeInterval(Unlocks.waitingTime) }.max()
            )
        }
        BlockBoard(groups: groups, partner: Unlocks.partnerName).share()
    }

    /// Blocks a group by hand from outside its screen. Returns why it couldn't, if it couldn't.
    static func block(_ id: BlockGroup.ID, minutes: Int, now: Date = .now) -> String? {
        var plan = load()
        guard let index = plan.groups.firstIndex(where: { $0.id == id }) else { return "Ese grupo ya no existe." }
        // Already blocked: a shorter time would loosen it.
        guard !BlockLock.isLocked(plan.groups[index], at: now) else { return nil }
        plan.groups[index].schedule.manual = .block(until: now.addingTimeInterval(TimeInterval(minutes * 60)))
        if let problem = BlockText.problem(with: plan) { return problem }
        save(plan)
        apply(plan, at: now)
        do { try monitor(plan, now: now) } catch { return "El sistema no aceptó el horario." }
        return nil
    }

    /// Puts up or takes down each group's shield for what the plan says at `date`.
    static func apply(_ plan: Plan = load(), at date: Date = .now) {
        legacyStore.clearAllSettings()
        for group in plan.groups { apply(group, at: date) }
        adultStore.webContent.blockedByFilter = plan.blocksAdult ? .auto() : nil
        GymBlock.apply(at: date)
    }

    /// Apps the other parent freed stay open in every group that covers them,
    /// over the schedules and over a block by hand.
    static func apply(_ group: BlockGroup, at date: Date = .now, asks: [Unlocks.Ask] = Unlocks.load()) {
        let selection = group.selection
        let store = group.store
        let free = Unlocks.free(at: date, in: asks)
        guard group.hasApps, group.schedule.isBlocked(at: date), !free.groups.contains(group.id) else {
            store.clearAllSettings()
            return
        }
        let cut = ShieldCut.cut(
            applications: selection.applicationTokens, categories: selection.categoryTokens, domains: selection.webDomainTokens,
            freeApplications: free.applications, freeDomains: free.domains
        )
        store.shield.applications = cut.applications.isEmpty ? nil : cut.applications
        store.shield.applicationCategories = cut.categories.isEmpty ? nil : .specific(cut.categories, except: cut.categoryExceptions)
        store.shield.webDomains = cut.domains.isEmpty ? nil : cut.domains
        store.shield.webDomainCategories = cut.categories.isEmpty ? nil : .specific(cut.categories, except: cut.domainCategoryExceptions)
    }

    private static var unlockActivity: DeviceActivityName { DeviceActivityName("unlocks") }

    /// Wakes the monitor when the next freed app has to block again.
    static func monitorUnlocks(now: Date = .now) {
        let center = DeviceActivityCenter()
        center.stopMonitoring([unlockActivity])
        guard let end = Unlocks.nextEnd(after: now) else { return }
        try? center.startMonitoring(unlockActivity, during: oneOff(from: now, until: end))
    }

    /// Asks the system to wake the monitor at every start and end, so the
    /// shields change with the app closed.
    static func monitor(_ plan: Plan, now: Date = .now) throws {
        let center = DeviceActivityCenter()
        center.stopMonitoring()
        for group in plan.groups {
            let prefix = String(group.id.uuidString.prefix(8))
            if group.schedule.rules.contains(where: \.isOn) {
                for (index, window) in group.schedule.blockedWindows.enumerated() {
                    let schedule = DeviceActivitySchedule(
                        intervalStart: components(window.lowerBound),
                        intervalEnd: components(window.upperBound + 1),
                        repeats: true
                    )
                    try center.startMonitoring(.init("g\(prefix)-\(index)"), during: schedule)
                }
            }
            if let until = group.schedule.change(after: now), group.schedule.manual != nil {
                try center.startMonitoring(.init("m\(prefix)"), during: oneOff(from: now, until: until))
            }
        }
        monitorUnlocks(now: now)
        try GymBlock.monitor(now: now)
    }

    /// The system refuses intervals under 15 minutes; a shorter one ends later
    /// and wakes the monitor with the warning at the real end instead.
    static func oneOff(from now: Date, until: Date) -> DeviceActivitySchedule {
        let end = max(until, now.addingTimeInterval(16 * 60))
        let early = Int(end.timeIntervalSince(until))
        let calendar = Calendar.current
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(fields, from: now),
            intervalEnd: calendar.dateComponents(fields, from: end),
            repeats: false,
            warningTime: early > 0 ? DateComponents(second: early) : nil
        )
    }

    static func components(_ minuteOfWeek: Int) -> DateComponents {
        let minute = minuteOfWeek % BlockSchedule.week
        let day = minute / (24 * 60)
        // Back to the calendar's weekdays, where Sunday is 1.
        return DateComponents(hour: minute % (24 * 60) / 60, minute: minute % 60, weekday: (day + 1) % 7 + 1)
    }
}

/// While a group is blocked nothing on this phone may loosen it: only time
/// the other parent gives frees it before its schedule does.
nonisolated enum BlockLock {
    /// Whether the group's shield is up now, before anything the other parent gave.
    static func isLocked(_ group: BlockGroup, at now: Date) -> Bool {
        group.hasApps && group.schedule.isBlocked(at: now)
    }

    /// Why going from `old` to `new` isn't allowed, if it isn't.
    static func problem(from old: Blocking.Plan, to new: Blocking.Plan, at now: Date) -> String? {
        if old.blocksAdult, !new.blocksAdult { return "Este filtro no se puede apagar." }
        for before in old.groups where isLocked(before, at: now) {
            guard let after = new.groups.first(where: { $0.id == before.id }) else { return message }
            let selectionShrank = !before.selection.applicationTokens.isSubset(of: after.selection.applicationTokens)
                || !before.selection.categoryTokens.isSubset(of: after.selection.categoryTokens)
                || !before.selection.webDomainTokens.isSubset(of: after.selection.webDomainTokens)
            let scheduleChanged = before.schedule.rules != after.schedule.rules || before.schedule.breaks != after.schedule.breaks
            if selectionShrank || scheduleChanged || !isLocked(after, at: now) { return message }
            if case .block(let until) = after.schedule.manual, let until, case .block(let old?) = before.schedule.manual, until < old { return message }
        }
        return nil
    }

    static var message: String {
        "Mientras está bloqueado no se puede aflojar. Pídele tiempo a \(Unlocks.partnerName)."
    }
}

/// Groups and schedules sent in a link, so they don't have to be set up by
/// hand. Apps can't travel in a link: each group's are chosen on the phone.
nonisolated struct BlockingSetup: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        struct Rule: Codable, Equatable, Sendable {
            var name: String
            var days: [Int]
            var start: Int
            var end: Int
        }

        struct Break: Codable, Equatable, Sendable {
            var start: Int
            var length: Int
        }

        var name: String
        var rules: [Rule]
        var breaks: [Break]?
        /// Minutes it stays free from the moment the link is opened.
        var freeFor: Int?
    }

    var groups: [Group]

    /// `alfonsobries://bloqueo/configurar?datos=<base64url JSON>`
    init?(url: URL) {
        guard url.scheme == "alfonsobries", url.host() == "bloqueo", url.path() == "/configurar",
              var text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "datos" })?.value
        else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text), let setup = try? JSONDecoder().decode(Self.self, from: data), !setup.groups.isEmpty else { return nil }
        self = setup
    }

    /// The groups it describes. A group with the same name keeps the apps it had.
    func groups(replacing current: [BlockGroup], now: Date = .now) -> [BlockGroup] {
        groups.map { setup in
            var group = current.first { $0.name.localizedCaseInsensitiveCompare(setup.name) == .orderedSame } ?? BlockGroup(name: setup.name)
            group.name = setup.name
            group.schedule.rules = setup.rules.map {
                BlockSchedule.Rule(name: $0.name, kind: .daily, days: Set($0.days.filter { (0 ..< 7).contains($0) }), start: $0.start, end: $0.end)
            }
            group.schedule.breaks = (setup.breaks ?? []).map { BlockSchedule.Break(start: $0.start, length: $0.length) }
            group.schedule.manual = setup.freeFor.map { .unblock(until: now.addingTimeInterval(TimeInterval($0 * 60))) }
            return group
        }
    }
}

nonisolated extension BlockText {
    /// Why a plan can't be handed to the system, if it can't.
    static func problem(with plan: Blocking.Plan) -> String? {
        let total = plan.groups.reduce(GymBlock.load().monitors) { $0 + $1.monitors }
        if total > Blocking.maximumSchedules {
            return "Son demasiados horarios y descansos para el sistema (\(total) de \(Blocking.maximumSchedules)). Junta días, quita descansos o apaga algún horario."
        }
        return nil
    }
}
