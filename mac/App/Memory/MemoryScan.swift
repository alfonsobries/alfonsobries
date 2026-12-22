import AppKit
import Foundation

/// Processes that belong together: an app with its helpers, a simulator, a dev
/// server with everything it started.
nonisolated struct MemoryItem: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case servers = "servidores", browsers = "navegadores", builds = "compilaciones", simulators = "simuladores", emulators = "emuladores"
        case models = "modelos", agents = "sesiones", apps, other = "otros", services = "servicios"

        var title: String {
            switch self {
            case .servers: "Servidores de desarrollo"
            case .browsers: "Navegadores de pruebas"
            case .builds: "Compiladores"
            case .simulators: "Simuladores de iPhone"
            case .emulators: "Emuladores de Android"
            case .models: "Modelos de IA"
            case .agents: "Sesiones de agentes"
            case .apps: "Apps"
            case .other: "Otros procesos"
            case .services: "Servicios"
            }
        }

        var icon: String {
            switch self {
            case .servers: "server.rack"
            case .browsers: "globe"
            case .builds: "hammer"
            case .simulators: "iphone"
            case .emulators: "candybarphone"
            case .models: "brain"
            case .agents: "terminal"
            case .apps: "macwindow"
            case .other: "gearshape"
            case .services: "cylinder.split.1x2"
            }
        }
    }

    /// A number is reused by the system: with when it started, it is one process.
    struct Member: Codable, Equatable, Sendable { let pid: Int32; let started: Date }

    let id: String
    let kind: Kind
    var title: String
    var detail: String
    var verdict: SpaceItem.Verdict
    var memory: Int64
    var since: Date
    var folder: String?
    var command: String
    var ports: [Int] = []
    var session: String?
    var members: [Member]

    var isReady: Bool { verdict == .ready }
    var canChoose: Bool { if case .keep = verdict { false } else { true } }
    var note: String? { switch verdict { case .ready: nil; case let .review(why), let .keep(why): why } }
    var state: String { isReady ? "ready" : canChoose ? "review" : "keep" }
}

/// Everything known of the Mac at one moment, to decide without asking it again.
nonisolated struct MemoryContext: Sendable {
    var processes: [ProcessEntry] = []
    var sessions: [AgentSession] = []
    var ports: [Int32: [Int]] = [:]
    /// What launchd keeps running: stopping it only makes it start again.
    var managed: Set<Int32> = []
    var front: String?
    var own: Int32 = getpid()
    var now = Date.now
    var exists: @Sendable (String) -> Bool = Disk.exists
    var deviceName: @Sendable (String) -> String? = { id in
        NSDictionary(contentsOfFile: NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices/\(id)/device.plist")?["name"] as? String
    }
}

nonisolated enum MemoryScan {
    static func run() async -> [MemoryItem] {
        var context = MemoryContext(processes: ProcessTable.read())
        async let listening = Shell.run("lsof", ["-nP", "-a", "-u", NSUserName(), "-iTCP", "-sTCP:LISTEN", "-Fpn"], seconds: 20)
        async let jobs = Shell.run("launchctl", ["list"], seconds: 10)
        // A session is using what its commands named: a checkout, a simulator or an emulator.
        context.sessions = await AgentSessions.read(touching: names(in: context.processes))
        context.ports = await ports(listening.output)
        context.managed = await Set(jobs.output.split(separator: "\n").filter { !$0.contains("application.") }.compactMap { $0.split(separator: "\t").first.flatMap { Int32($0) } })
        context.front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleURL?.path }
        return groups(context)
    }

    static func ports(_ lsof: String) -> [Int32: [Int]] {
        var found: [Int32: Set<Int>] = [:], pid: Int32 = 0
        for line in lsof.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n", let port = line.split(separator: ":").last.flatMap({ Int($0) }) { found[pid, default: []].insert(port) }
        }
        return found.mapValues { $0.sorted() }
    }

    private static func names(in processes: [ProcessEntry]) -> [String] {
        var names: Set<String> = []
        for process in processes {
            if let id = simulator(process) { names.insert(id) }
            if let emulator = emulator(process) { names.formUnion([emulator.name, emulator.serial].compactMap(\.self)) }
            if let checkout = checkout(process.folder, exists: Disk.exists) { names.insert(checkout) }
        }
        return Array(names)
    }

    // MARK: What each process is

    private static func simulator(_ process: ProcessEntry) -> String? {
        guard process.name == "launchd_sim" else { return nil }
        return process.command.firstMatch(of: /Devices\/([0-9A-F-]{36})\//).map { String($0.1) }
    }

    private static func emulator(_ process: ProcessEntry) -> (name: String, serial: String?)? {
        guard process.name.hasPrefix("qemu-system"), let name = process.command.firstMatch(of: /-avd (\S+)/) else { return nil }
        return (String(name.1), process.command.firstMatch(of: /-port (\d+)/).map { "emulator-\($0.1)" })
    }

    private static func isAgent(_ process: ProcessEntry) -> Bool {
        ["claude", "codex", "opencode"].contains(process.command.split(separator: " ").first?.split(separator: "/").last.map(String.init) ?? "") && !process.command.contains(" serve")
    }

    private static func isShell(_ process: ProcessEntry) -> Bool { ["zsh", "bash", "sh", "fish", "login", "tmux", "screen", "sshd", "launchd", "caffeinate", "sleep"].contains(process.name) }

    /// A browser nobody sees, or a program that works without a window.
    private static func isHeadless(_ process: ProcessEntry) -> Bool {
        ["--headless", "ms-playwright", "/.cache/puppeteer/", "Google Chrome for Testing", "chrome-headless-shell"].contains { process.command.contains($0) || process.program.contains($0) }
    }

    private static func bundle(_ process: ProcessEntry) -> String? {
        // Compilers come inside Xcode and Android Studio, and run without them.
        if process.program.contains("/Contents/Developer/") || process.program.contains("/Contents/jbr/") { return nil }
        guard !isHeadless(process), process.command.firstMatch(of: /\s(-b|--background)\s/) == nil, let end = process.program.range(of: ".app/Contents/") ?? process.program.range(of: ".app/", options: .backwards) else { return nil }
        return String(process.program[..<end.lowerBound]) + ".app"
    }

    private static func isSystem(_ process: ProcessEntry) -> Bool {
        process.program.isEmpty || ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/", "/Library/Developer/PrivateFrameworks/", "/private/var/run/com.apple."].contains { process.program.hasPrefix($0) }
    }

    private static func isService(_ process: ProcessEntry) -> Bool {
        process.program.contains("/Flock/") || process.program.contains("/Herd/") || ["mysqld", "postgres", "redis-server", "nginx", "php-fpm", "dnsmasq", "mongod", "colima", "limactl"].contains(process.name)
    }

    private static func serviceName(_ process: ProcessEntry) -> String {
        ["mysqld": "MySQL", "postgres": "PostgreSQL", "redis-server": "Redis", "mongod": "MongoDB", "colima": "Colima", "limactl": "Colima"][process.name] ?? (process.program.contains("/Herd/") ? "Herd" : "Flock")
    }

    /// The commands that start a development server, and what they start.
    static func isServer(_ command: String) -> Bool {
        let patterns: [Regex<Substring>] = [
            /\bartisan\s+(?:serve|horizon|queue:|pail|schedule:work|reverb|octane|dev\b|inertia:start-ssr|nightwatch)/, /\bphp[\d.]*\s+-S\s/, /\bexpo\s+(?:start|run)\b/, /\bmetro\b/, /react-native\s+start/,
            /\bvite\b/, /\bnext(?:-server|\s+dev)\b/, /\bnuxt\b/, /\bastro\s+dev\b/, /\bremotion\s+studio\b/, /\bstripe\s+listen\b/, /\bngrok\b/, /\bcloudflared\s+tunnel\b/, /\bconcurrently\b/, /@laravel\/multiplex/,
            /\b(?:pnpm|npm|yarn|bun)\s+(?:run\s+)?(?:dev|start|play|serve|web|watch)\b/, /\bcomposer\s+(?:run\s+)?(?:dev|serve|start)\b/, /\bnodemon\b/, /\btsx\s+watch\b/, /\bwrangler\s+dev\b/, /\bhttp\.server\b/, /\bcargo[ -]watch\b/,
        ]
        return patterns.contains { command.firstMatch(of: $0) != nil }
    }

    private static func isBuild(_ command: String) -> Bool { command.contains("GradleDaemon") || command.contains("KotlinCompileDaemon") }

    private static func isCompiler(_ process: ProcessEntry) -> Bool {
        ["swift-frontend", "swift-build", "clang", "rustc", "cargo", "cargo-nextest", "xcodebuild", "ibtoold", "actool", "SWBBuildService"].contains(process.name)
    }

    private static func isModel(_ command: String) -> Bool { command.contains("llama-server") || command.contains("ollama") || command.firstMatch(of: /(?i)ComfyUI\/main\.py/) != nil || command.contains("mlx_lm") }

    static func checkout(_ folder: String, exists: (String) -> Bool) -> String? {
        var path = folder
        while path.hasPrefix(NSHomeDirectory() + "/") {
            if exists(path + "/.git") { return path }
            path = (path as NSString).deletingLastPathComponent
        }
        return nil
    }

    // MARK: Groups

    static func groups(_ context: MemoryContext) -> [MemoryItem] {
        let all = Dictionary(context.processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        func above(_ process: ProcessEntry) -> [ProcessEntry] {
            var chain: [ProcessEntry] = [], next = all[process.parent], seen: Set<Int32> = [process.pid]
            while let current = next, seen.insert(current.pid).inserted {
                chain.append(current)
                next = all[current.parent]
            }
            return chain
        }
        // Whoever asks can't be closed by asking.
        let asking = Set([context.own] + (all[context.own].map(above) ?? []).map(\.pid))
        let agentsAlive = Dictionary(context.sessions.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })

        var members: [String: [ProcessEntry]] = [:], tops: [String: ProcessEntry] = [:], agentOf: [String: ProcessEntry] = [:]
        for process in context.processes {
            let chain = above(process), line = [process] + chain
            var key: String?, top = process
            if let device = line.first(where: { simulator($0) != nil }) { key = "sim:" + simulator(device)!; top = device }
            else if let machine = line.first(where: { emulator($0) != nil }) { key = "emu:" + emulator(machine)!.name; top = machine }
            else if isAgent(process) { key = "agente:\(process.pid)" }
            else if let service = line.first(where: isService) { key = "servicio:" + serviceName(service); top = service }
            // Helpers of the agent's own program.
            else if process.program.contains("/.local/share/claude/") { key = chain.first(where: isAgent).map { "agente:\($0.pid)" } }
            else if isSystem(process) { key = "macos" }
            else if let path = bundle(process) { key = "app:" + path; if let main = tops["app:" + path], main.started < process.started { top = main } }
            else if isShell(process) { key = nil }
            else {
                // Up to what started it: a terminal, an agent, an app or the system.
                for parent in chain {
                    if isShell(parent) || isAgent(parent) || isSystem(parent) || bundle(parent) != nil { break }
                    top = parent
                }
                key = "proceso:\(top.pid)"
                agentOf[key!] = chain.first(where: isAgent)
                // The tools of a session are part of it.
                let own = line.prefix { $0.pid != top.pid } + [top]
                if let agent = agentOf[key!], own.contains(where: { $0.command.localizedCaseInsensitiveContains("mcp") }) { key = "agente:\(agent.pid)"; top = agent }
            }
            guard let key else { continue }
            members[key, default: []].append(process)
            if tops[key] == nil || key.hasPrefix("app:") || top.pid == process.pid { tops[key] = top }
        }

        return members.compactMap { key, group in
            guard let top = tops[key], let kind = kind(of: key, group) else { return nil }
            // Too small to matter for the memory.
            if [.apps, .browsers, .agents, .services].contains(kind), group.reduce(0, { $0 + $1.memory }) < 20_000_000, !(kind == .agents && agentsAlive[top.pid] != nil) { return nil }
            let folder = group.map(\.folder).first { $0.hasPrefix(NSHomeDirectory() + "/") }
            let checkout = folder.flatMap { Self.checkout($0, exists: context.exists) }
            let session = agentOf[key].flatMap { agentsAlive[$0.pid] }
            var item = MemoryItem(id: key, kind: kind, title: title(key, top, kind), detail: "", verdict: .ready, memory: group.reduce(0) { $0 + $1.memory }, since: top.started,
                                  folder: checkout ?? folder, command: safe(top.command), ports: Array(Set(group.flatMap { context.ports[$0.pid] ?? [] })).sorted(), session: session?.name,
                                  members: group.map { .init(pid: $0.pid, started: $0.started) })
            item.detail = [kind == .apps ? nil : checkout.map { ($0 as NSString).lastPathComponent }, item.ports.isEmpty ? nil : "puerto \(item.ports.prefix(3).map(String.init).joined(separator: ", "))"].compactMap(\.self).joined(separator: " · ")
            if group.contains(where: { asking.contains($0.pid) }) {
                item.verdict = .keep("Desde aquí se está preguntando")
            } else {
                item.verdict = verdict(item, top: top, group: group, agent: agentOf[key], session: session, own: key.hasPrefix("agente:") ? agentsAlive[top.pid] : nil, checkout: checkout, context: context)
            }
            if kind == .agents, let own = agentsAlive[top.pid] { item.title = own.name }
            return item
        }.sorted { ($0.memory, $1.id) > ($1.memory, $0.id) }
    }

    private static func kind(of key: String, _ group: [ProcessEntry]) -> MemoryItem.Kind? {
        if key.hasPrefix("sim:") { return .simulators }
        if key.hasPrefix("emu:") { return .emulators }
        if key.hasPrefix("agente:") { return .agents }
        if key.hasPrefix("servicio:") || key == "macos" { return .services }
        if group.contains(where: { isModel($0.command) }) { return .models }
        if key.hasPrefix("app:") { return .apps }
        if group.contains(where: { isServer($0.command) }) { return .servers }
        if group.contains(where: isHeadless) { return .browsers }
        if group.contains(where: { isBuild($0.command) || isCompiler($0) }) { return .builds }
        // Small things that aren't any of these are only noise.
        return group.reduce(0) { $0 + $1.memory } >= 50_000_000 ? .other : nil
    }

    private static func title(_ key: String, _ top: ProcessEntry, _ kind: MemoryItem.Kind) -> String {
        switch kind {
        case .simulators: return NSDictionary(contentsOfFile: NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices/\(key.dropFirst(4))/device.plist")?["name"] as? String ?? "Simulador"
        case .emulators: return String(key.dropFirst(4))
        case .services: return key == "macos" ? "macOS" : String(key.dropFirst(9))
        case .apps: return ((key as NSString).lastPathComponent as NSString).deletingPathExtension
        case .agents: return top.name
        case .builds: return top.command.contains("KotlinCompileDaemon") ? "Kotlin" : top.command.contains("GradleDaemon") ? "Gradle" : String(short(safe(top.command)).prefix(60))
        case .models: return top.command.contains("ComfyUI") ? "ComfyUI" : top.command.firstMatch(of: /--alias (\S+)/).map { String($0.1) } ?? top.name
        case .browsers: return "Chrome de pruebas"
        case .servers, .other: return String(short(safe(top.command)).prefix(60))
        }
    }

    // MARK: Verdict

    private static func verdict(_ item: MemoryItem, top: ProcessEntry, group: [ProcessEntry], agent: ProcessEntry?, session: AgentSession?, own: AgentSession?, checkout: String?, context: MemoryContext) -> SpaceItem.Verdict {
        func hours(_ date: Date) -> Double { context.now.timeIntervalSince(date) / 3600 }
        /// The session that named it last in one of its commands.
        func user(_ names: [String], within limit: Double) -> (name: String, ago: Date)? {
            context.sessions.flatMap { session in names.compactMap { name in session.touched[name].map { (session.name, $0) } } }.filter { hours($0.1) < limit }.max { $0.1 < $1.1 }
        }
        switch item.kind {
        case .services: return .keep(item.id == "macos" ? "Es del sistema" : "Lo usan tus sitios")
        case .agents:
            guard let own else { return .review("No se sabe qué está haciendo") }
            if own.isBusy { return .keep("Está trabajando") }
            return .review("En espera desde \(ago(own.updated, context.now)). Se puede retomar después")
        case .simulators, .emulators:
            let names: [String] = item.kind == .simulators ? [String(item.id.dropFirst(4))] : emulator(top).map { [$0.name, $0.serial].compactMap(\.self) } ?? []
            if context.processes.contains(where: { $0.name.hasPrefix("xcodebuild") && names.contains(where: $0.command.contains) }) { return .keep("Se está probando algo ahí") }
            if let user = user(names, within: 2) { return .keep("La sesión «\(user.name)» lo usó \(ago(user.ago, context.now))") }
            if let user = user(names, within: 48) { return .review("La sesión «\(user.name)» lo usó \(ago(user.ago, context.now))") }
            return hours(item.since) < 1 ? .review("Se prendió \(ago(item.since, context.now))") : .ready
        case .apps:
            let path = String(item.id.dropFirst(4))
            if path.hasSuffix("/Alfonso.app") { return .keep("Es esta app") }
            if path.hasSuffix("/Flock.app") || path.hasSuffix("/Herd.app") { return .keep("Sirve tus sitios") }
            if path == context.front { return .keep("La estás usando") }
            // Closing a terminal closes every session that runs in it.
            let terminals = ["iTerm", "Terminal", "Ghostty", "Warp", "kitty", "WezTerm", "Alacritty"]
            if !context.sessions.isEmpty, terminals.contains(item.title) { return .keep("Ahí corren tus sesiones") }
            let pids = Set(group.map(\.pid))
            if context.processes.contains(where: { process in context.sessions.contains { $0.pid == process.pid } && climbs(from: process, to: pids, context.processes) }) { return .keep("Ahí corren tus sesiones") }
            return .review("Abierta desde \(ago(item.since, context.now))")
        case .servers, .browsers, .builds, .models, .other: break
        }

        if let folder = group.map(\.folder).first(where: { $0.hasPrefix(NSHomeDirectory() + "/") }), !context.exists(folder) { return .ready }
        if context.managed.contains(top.pid) { return .keep("macOS lo mantiene prendido") }
        if item.kind == .builds, group.contains(where: { isBuild($0.command) }) {
            let isBuilding = context.processes.contains { $0.command.contains("GradleWrapperMain") || $0.command.contains("gradle-wrapper.jar") || $0.command.contains("GradleMain") }
            return isBuilding ? .keep("Está compilando") : .ready
        }
        if let session { return session.isBusy ? .keep("La usa la sesión «\(session.name)»") : .review("La abrió la sesión «\(session.name)», que está en espera") }
        if agent != nil { return .review("La abrió un agente") }
        if item.kind == .builds { return .keep("Está compilando") }
        if item.kind == .models { return .review("Puede haber un chat abierto") }
        if top.parent != 1 { return .review("Está abierta en una terminal") }
        if let checkout, let user = user([checkout], within: 24) { return .review("Quedó suelta. La sesión «\(user.name)» trabajó en ese proyecto \(ago(user.ago, context.now))") }
        if item.kind == .other { return .review("Quedó suelta desde \(ago(item.since, context.now))") }
        return hours(item.since) < 0.5 ? .review("Empezó \(ago(item.since, context.now))") : .ready
    }

    private static func climbs(from process: ProcessEntry, to pids: Set<Int32>, _ all: [ProcessEntry]) -> Bool {
        let table = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var next: ProcessEntry? = process, left = 30
        while let current = next, left > 0 {
            if pids.contains(current.pid) { return true }
            next = table[current.parent]
            left -= 1
        }
        return false
    }

    static func ago(_ date: Date, _ now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return minutes < 1 ? "hace un momento" : minutes < 60 ? "hace \(minutes) min" : minutes < 48 * 60 ? "hace \(minutes / 60) h" : "hace \(minutes / 1440) días"
    }

    // MARK: Text

    /// Commands carry passwords and keys more often than they should.
    static func safe(_ command: String) -> String {
        command.replacing(/(?i)\b(sk|rk|pk|whsec|ghp|gho|xox[a-z])[_-][A-Za-z0-9_-]{8,}/) { "\($0.1)_…" }
            .replacing(/(?i)((?:password|passwd|token|secret|api-?key|auth)[a-z_-]*[= ])\S+/) { "\($0.1)…" }
            .replacing(/:\/\/[^\/\s:@]+:[^\/\s@]+@/, with: "://…@")
    }

    private static func short(_ command: String) -> String {
        command.replacing(/\S*\/node_modules\/(?:\S*\/)?(?:\.bin\/)?/, with: "").replacing(/\S*\/(?=[^\/\s]+(?:\s|$))/, with: "")
    }
}

/// Closes what was chosen, checking first that each process is still the same.
nonisolated enum MemoryCloser {
    @concurrent static func close(_ item: MemoryItem) async -> String? {
        guard item.canChoose else { return item.note }
        // It could have been picked up by somebody since it was listed.
        guard let now = await MemoryScan.run().first(where: { $0.id == item.id }) else { return nil }
        guard now.canChoose else { return now.note }

        switch now.kind {
        case .simulators:
            let result = await Shell.run("xcrun", ["simctl", "shutdown", String(now.id.dropFirst(4))])
            return result.isGood ? nil : result.problem
        case .apps:
            let path = String(now.id.dropFirst(4))
            let isAsked = await MainActor.run { NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path }?.terminate() ?? false }
            guard isAsked else { return "No se pudo cerrar." }
            // It can be asking whether to save something, and that is for a person.
            return await isGone(now.members, seconds: 10) ? nil : "Te está preguntando algo antes de cerrar."
        default:
            send(SIGTERM, to: now.members)
            if await isGone(now.members, seconds: 5) { return nil }
            send(SIGKILL, to: now.members)
            return await isGone(now.members, seconds: 2) ? nil : "Sigue abierto."
        }
    }

    private static func isAlive(_ member: MemoryItem.Member) -> Bool { ProcessTable.entry(member.pid)?.started == member.started }

    private static func send(_ signal: Int32, to members: [MemoryItem.Member]) {
        for member in members where member.pid > 1 && isAlive(member) { kill(member.pid, signal) }
    }

    private static func isGone(_ members: [MemoryItem.Member], seconds: Double) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while members.contains(where: isAlive) {
            if Date.now > end { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return true
    }
}
