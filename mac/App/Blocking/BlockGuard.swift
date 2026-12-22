import AppKit

/// Keeps the plan in force: covers tabs and closes apps while their group is blocked.
@Observable
final class BlockGuard {
    private(set) var plan = MacPlan()
    private(set) var now = Date.now
    /// Browsers that are open and won't let this app see their pages.
    private(set) var unseen: [Browser] = []
    /// The last thing it covered or closed: what somebody would ask time for.
    private(set) var lastPaused: Asked?
    let asks: Asks
    let adult: AdultList
    var problem: String?

    @ObservationIgnored private let file: PlanFile
    @ObservationIgnored private var readAt: Date?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var busy: Set<Browser> = []
    @ObservationIgnored private var tick = 0
    /// The system's question comes up by itself once; after that, from the panel.
    @ObservationIgnored private var asked: Set<Browser> = []
    @ObservationIgnored private var askedToClose: [pid_t: Date] = [:]
    @ObservationIgnored private let notice = PauseNotice()
    @ObservationIgnored private let sync: PlanSync
    @ObservationIgnored private var refusedSince: [Browser: Date] = [:]
    /// Apple events block until the browser answers, so each has its own queue.
    @ObservationIgnored private var queues: [Browser: DispatchQueue] = [:]

    init(file: PlanFile = .standard, asks: Asks = Asks(), adult: AdultList = AdultList()) {
        self.file = file
        sync = PlanSync(file: file)
        self.asks = asks
        self.adult = adult
        reload()
    }

    var blockedGroups: [MacGroup] { plan.blockedGroups(at: now) }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Plan

    func change(_ edit: (inout MacPlan) throws -> Void) {
        do {
            // The command line may have written since the last look.
            var fresh = try file.load()
            try edit(&fresh)
            try file.save(fresh)
            plan = fresh
            readAt = file.changedAt
            check()
            share()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// With this person's other Macs.
    private func share() {
        guard loop != nil, Session.shared.person?.member == .alfonso, let api = Session.shared.api else { return }
        Task { await sync.sync(api) }
    }

    func save(_ group: MacGroup) {
        change { plan in
            if let index = plan.groups.firstIndex(where: { $0.id == group.id }) { plan.groups[index] = group } else { plan.groups.append(group) }
        }
    }

    private func reload() {
        let changed = file.changedAt
        guard changed != readAt || readAt == nil else { return }
        do {
            let fresh = try file.load()
            if fresh != plan { plan = fresh }
        } catch {
            // What was in force stays in force.
            problem = error.localizedDescription
        }
        readAt = changed ?? .distantPast
    }

    // MARK: - Enforcing

    private func check() {
        now = .now
        tick += 1
        reload()
        if tick % 60 == 5 { share() }
        if tick % 5 == 0, asks.isWaiting(at: now) { Task { await hear() } }

        let groups = blockedGroups
        let sites = Set(groups.flatMap(\.sites))
        if plan.blocksAdult { adult.keep(at: now) }
        let adultSites = plan.blocksAdult ? adult.sites : []
        let hasSites = !sites.isEmpty || !adultSites.isEmpty
        closeApps(Set(groups.flatMap(\.apps)), sites: hasSites)

        guard hasSites else {
            if !unseen.isEmpty { unseen = [] }
            return
        }

        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        for browser in Browser.supported where !NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).isEmpty {
            // The one in use is looked at every second; the others need less.
            guard browser.id == front || tick % 5 == 1 else { continue }
            look(at: browser, for: sites, adult: adultSites, until: end(of: groups))
        }
        unseen.removeAll { NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty }
    }

    /// One time for the page only when every blocked group agrees on it.
    private func end(of groups: [MacGroup]) -> Date? {
        let ends = Set(groups.filter { !$0.sites.isEmpty }.map { $0.schedule.change(after: now) })
        return ends.count == 1 ? ends.first ?? nil : nil
    }

    private func look(at browser: Browser, for sites: Set<String>, adult: Set<String>, until: Date?) {
        guard busy.insert(browser).inserted else { return }
        let queue = queues[browser] ?? DispatchQueue(label: "browser.\(browser.id)", qos: .userInitiated)
        queues[browser] = queue
        let free = asks.freeSites(at: now)
        queue.async { [weak self] in
            let permission = browser.permission()
            let covered = permission == .granted ? (try? browser.cover { site in
                // An adult site has no hour to come back at.
                PausePage.address(until: sites.contains(site) ? until : nil)
            } where: { address in
                Sites.match(address, in: adult) ?? Sites.paused(address, in: sites, except: free)
            }) ?? [] : []
            // Nobody asks for time on an adult site, so its name never leaves here.
            let askable = covered.filter { !adult.contains($0) }
            Task { await self?.looked(at: browser, permission: permission, covered: askable) }
        }
    }

    private func looked(at browser: Browser, permission: Browser.Permission, covered: [String]) {
        busy.remove(browser)
        if let site = covered.last { lastPaused = .site(site) }
        if permission == .denied { close(browser) } else { refusedSince[browser] = nil }
        if permission == .denied || permission == .notAsked {
            if !unseen.contains(browser) { unseen.append(browser) }
            if permission == .notAsked, asked.insert(browser).inserted { allow(browser) }
        } else if unseen.contains(browser) {
            unseen.removeAll { $0 == browser }
        }
    }

    /// A browser that won't show its pages would be a way around: it gets a minute
    /// to be allowed.
    private func close(_ browser: Browser) {
        let since = refusedSince[browser] ?? now
        refusedSince[browser] = since
        guard now.timeIntervalSince(since) > 60 else { return }
        refusedSince[browser] = nil
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: browser.id) { app.terminate() }
        notice.show("\(browser.name) se cerró: permítele a Alfonso ver sus páginas desde Bloqueo")
    }

    /// Shows the system's question, or its settings when it was already refused.
    func allow(_ browser: Browser) {
        let queue = queues[browser] ?? DispatchQueue(label: "browser.\(browser.id)")
        queues[browser] = queue
        queue.async {
            guard browser.permission(asking: true) == .denied else { return }
            Task { @MainActor in
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        }
    }

    /// Says each answer once, even with the panel closed.
    private func hear() async {
        for ask in await asks.refresh() {
            if ask.isFree(at: .now), let until = ask.until {
                notice.show("\(asks.partner) liberó \(ask.about.name) hasta \(BlockText.when(until))")
            } else if ask.status == .denied {
                notice.show("\(asks.partner) dijo que no a \(ask.about.name)")
            }
        }
    }

    // MARK: - Apps

    /// The Mac can't be used without these.
    static let untouchable: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter", "com.apple.systempreferences",
    ]

    private func closeApps(_ apps: Set<String>, sites: Bool) {
        let running = NSWorkspace.shared.runningApplications
        let free = asks.freeApps(at: now)
        askedToClose = askedToClose.filter { pid, _ in running.contains { $0.processIdentifier == pid } }
        for app in running {
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !Self.untouchable.contains(id) else { continue }
            guard (apps.contains(id) && !free.contains(id)) || (sites && Browser.closed.contains(id)) else { continue }
            // Asked politely, so nothing unsaved is lost, and again if it stays.
            if let asked = askedToClose[app.processIdentifier], now.timeIntervalSince(asked) < 15 { continue }
            askedToClose[app.processIdentifier] = now
            app.terminate()
            let name = app.localizedName ?? "Esta app"
            if apps.contains(id) { lastPaused = .app(id: id, name: name) }
            notice.show("\(name) está en pausa", icon: app.icon)
        }
    }
}
