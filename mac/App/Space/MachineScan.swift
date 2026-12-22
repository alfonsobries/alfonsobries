import AppKit
import Foundation

/// What tools and the system leave outside the projects.
nonisolated enum MachineScan {
    private static let home = NSHomeDirectory()
    private static let library = NSHomeDirectory() + "/Library"

    static func sources(open: OpenFolders) -> [@Sendable () async -> [SpaceItem]] {
        [{ await xcode(open) }, simulators, android, packages, { await docker() }, models, agents, { appCaches() }, { personal() }, snapshots]
    }

    private static func children(of folder: String) -> [DiskEntry] { (Disk.entries(of: folder) ?? []).filter { !$0.name.hasPrefix(".") } }

    /// One item for a whole folder, if it is there.
    private static func folder(_ kind: SpaceKind, _ title: String, _ owner: String, _ path: String, _ verdict: SpaceItem.Verdict = .ready) -> SpaceItem? {
        Disk.exists(path) ? SpaceItem(kind, title: title, owner: owner, paths: [path], action: .delete, verdict: verdict) : nil
    }

    /// Who has something open right now, for what can't be deleted while it is.
    static func use(of item: SpaceItem) async -> String? {
        switch item.kind {
        case .simulators:
            guard case let .command(_, arguments) = item.action, let id = arguments.last else { return nil }
            let list = await Shell.run("xcrun", ["simctl", "list", "devices", "booted"])
            return !list.isGood ? list.problem : list.output.contains(id) ? "Está prendido" : nil
        case .android:
            guard let name = item.path.map({ (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }), item.path?.hasSuffix(".avd") == true else { return nil }
            return await Shell.run("pgrep", ["-fl", "qemu-system"]).output.contains(name) ? "Está prendido" : nil
        case .apps:
            guard let id = item.path.flatMap({ Bundle(url: URL(filePath: $0))?.bundleIdentifier }) else { return nil }
            return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == id } ? "Está abierta" : nil
        case .models:
            guard case let .command("ai", arguments) = item.action else { return nil }
            let own = await Shell.run("ai", ["models", "--json"], seconds: 15)
            return (try? JSONDecoder().decode(LocalModels.self, from: Data(own.output.utf8)))?.running == arguments.last ? "Está prendido" : nil
        case .packageCaches:
            // Chosen by hand while in use is a decision; one that looked ready isn't.
            guard item.isReady, let path = item.path else { return nil }
            return await cacheUse(path, commands: commands())
        default: return nil
        }
    }

    // MARK: Xcode

    private static func xcode(_ open: OpenFolders) async -> [SpaceItem] {
        let base = library + "/Developer/Xcode"
        let derived = children(of: base + "/DerivedData").filter { $0.kind == .folder }.map { entry in
            let path = base + "/DerivedData/" + entry.name
            let project = (NSDictionary(contentsOfFile: path + "/info.plist")?["WorkspacePath"] as? String)
            let isOrphan = project.map { !Disk.exists($0) } ?? false
            let name = entry.name.replacing(/-[a-z]{28}$/, with: "")
            let used = Disk.modified(path + "/info.plist") ?? entry.modified
            var item = SpaceItem(.derivedData, title: name, owner: project.map { SpaceText.path(($0 as NSString).deletingLastPathComponent) } ?? "Xcode", paths: [path], action: .delete, lastUsed: used)
            if isOrphan { item.owner = "Su proyecto ya no existe" } else { item.verdict = ProjectScan.verdict(lastUsed: used, process: nil) }
            if let use = OpenFolders.breaking(path, checkout: nil, processes: open.processes) { item.verdict = .keep(use) }
            return item
        }
        let archives = children(of: base + "/Archives").flatMap { day in
            children(of: "\(base)/Archives/\(day.name)").filter { $0.name.hasSuffix(".xcarchive") }.map { archive in
                SpaceItem(.archives, title: (archive.name as NSString).deletingPathExtension, owner: "Xcode", paths: ["\(base)/Archives/\(day.name)/\(archive.name)"], action: .trash,
                          verdict: .review("Tiene los símbolos de esa versión"), lastUsed: archive.modified)
            }
        }
        let support = ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport"].flatMap { group in
            children(of: "\(base)/\(group)").filter { $0.kind == .folder }.map { SpaceItem(.deviceSupport, title: $0.name, owner: String(group.prefix { $0 != " " }), paths: ["\(base)/\(group)/\($0.name)"], action: .delete, lastUsed: $0.modified) }
        }
        return derived + archives + support + [folder(.derivedData, "Vistas previas", "Xcode", base + "/UserData/Previews"), folder(.derivedData, "Cachés de Xcode", "Xcode", library + "/Caches/com.apple.dt.Xcode")].compactMap(\.self)
    }

    // MARK: Simulators

    nonisolated private struct Devices: Decodable {
        nonisolated struct Device: Decodable { let name: String; let udid: String; let state: String; let isAvailable: Bool?; let lastBootedAt: String?; let dataPath: String? }
        let devices: [String: [Device]]
    }

    nonisolated private struct Runtime: Decodable { let identifier: String?; let version: String?; let sizeBytes: Int64?; let deletable: Bool?; let platformIdentifier: String?; let lastUsedAt: String? }

    @Sendable private static func simulators() async -> [SpaceItem] {
        guard Disk.exists(library + "/Developer/CoreSimulator") else { return [] }
        let list = await Shell.run("xcrun", ["simctl", "list", "devices", "-j"])
        var items: [SpaceItem] = []
        if let data = try? JSONDecoder().decode(Devices.self, from: Data(list.output.utf8)) {
            for (runtime, devices) in data.devices {
                let system = runtime.split(separator: ".").last.map { String($0).replacing(/-(\d+)-(\d+)$/) { " \($0.1).\($0.2)" } } ?? ""
                let broken = devices.filter { $0.isAvailable == false }
                items += broken.map { device in
                    SpaceItem(.simulatorsUnavailable, title: device.name, owner: system, paths: [root(of: device)].compactMap(\.self), action: .command("xcrun", ["simctl", "delete", device.udid]), key: device.udid)
                }
                items += devices.filter { $0.isAvailable != false }.map { device in
                    let folder = root(of: device)
                    let used = folder.flatMap { Disk.modified($0 + "/device.plist") }
                    return SpaceItem(.simulators, title: device.name, owner: system, paths: [folder].compactMap(\.self), action: .command("xcrun", ["simctl", "delete", device.udid]),
                                     verdict: device.state == "Shutdown" ? .review("Se borra con sus apps y datos") : .keep("Está prendido"), lastUsed: used, key: device.udid)
                }
            }
        }
        let runtimes = await Shell.run("xcrun", ["simctl", "runtime", "list", "-j"])
        if let data = try? JSONDecoder().decode([String: Runtime].self, from: Data(runtimes.output.utf8)) { items += old(data) }
        if let caches = folder(.derivedData, "Cachés de simuladores", "Xcode", library + "/Developer/CoreSimulator/Caches") { items.append(caches) }
        return items
    }

    private static func root(of device: Devices.Device) -> String? { device.dataPath.map { ($0 as NSString).deletingLastPathComponent } }

    /// The newest of each platform stays: it is the one projects run on.
    private static func old(_ runtimes: [String: Runtime]) -> [SpaceItem] {
        Dictionary(grouping: runtimes.filter { $0.value.deletable == true }) { $0.value.platformIdentifier ?? "" }.flatMap { platform, versions in
            let sorted = versions.sorted { ($0.value.version ?? "").compare($1.value.version ?? "", options: .numeric) == .orderedAscending }
            return sorted.dropLast().map { id, runtime in
                let size = runtime.sizeBytes ?? 0
                return SpaceItem(.simulatorRuntimes, title: runtime.version ?? id, owner: platform.replacing("com.apple.platform.", with: ""), paths: [], action: .command("xcrun", ["simctl", "runtime", "delete", id]),
                                 verdict: .review("Hay uno más nuevo instalado"), size: DiskSize(used: size, freed: size), lastUsed: runtime.lastUsedAt.flatMap { try? Date($0, strategy: .iso8601) }, key: id)
            }
        }
    }

    // MARK: Android

    @Sendable private static func android() async -> [SpaceItem] {
        let sdk = library + "/Android/sdk"
        let running = await Shell.run("pgrep", ["-fl", "qemu-system"]).output
        let emulators = children(of: home + "/.android/avd").filter { $0.name.hasSuffix(".avd") }.map { entry in
            let path = home + "/.android/avd/" + entry.name
            let isOn = running.contains((entry.name as NSString).deletingPathExtension)
            return SpaceItem(.android, title: "Emulador \((entry.name as NSString).deletingPathExtension)", owner: "Android", paths: [path, path.replacing(/\.avd$/, with: ".ini")].filter(Disk.exists), action: .delete,
                             verdict: isOn ? .keep("Está prendido") : .review("Se borra con sus apps y datos"), lastUsed: Disk.modified(path + "/userdata-qemu.img.qcow2") ?? entry.modified)
        }
        let images = children(of: sdk + "/system-images").map { SpaceItem(.android, title: "Imagen \($0.name)", owner: "Android", paths: ["\(sdk)/system-images/\($0.name)"], action: .delete, verdict: .review("La usan los emuladores"), lastUsed: $0.modified) }
        let kits = children(of: sdk + "/ndk").map { SpaceItem(.android, title: "NDK \($0.name)", owner: "Android", paths: ["\(sdk)/ndk/\($0.name)"], action: .delete, verdict: .review("Puede que un proyecto pida esta versión"), lastUsed: $0.modified) }
        return emulators + images + kits
    }

    // MARK: Packages

    @Sendable private static func packages() async -> [SpaceItem] {
        let caches = library + "/Caches"
        let places: [(String, String)] = [
            ("npm", home + "/.npm/_cacache"), ("npx", home + "/.npm/_npx"), ("Yarn", caches + "/Yarn"), ("Yarn", home + "/.yarn/berry/cache"), ("Bun", home + "/.bun/install/cache"), ("pnpm (metadatos)", caches + "/pnpm"),
            ("Deno", caches + "/deno"), ("Composer", caches + "/composer"), ("Composer", home + "/.composer/cache"), ("CocoaPods", caches + "/CocoaPods"), ("Swift", caches + "/org.swift.swiftpm"), ("pip", caches + "/pip"),
            ("Poetry", caches + "/pypoetry"), ("Homebrew", caches + "/Homebrew"), ("Go", caches + "/go-build"), ("Cargo", home + "/.cargo/registry/cache"), ("Cargo (fuentes)", home + "/.cargo/registry/src"),
            ("Gradle", home + "/.gradle/caches"), ("Gradle (versiones)", home + "/.gradle/wrapper/dists"), ("Maven", home + "/.m2/repository"), ("Playwright", caches + "/ms-playwright"), ("Puppeteer", home + "/.cache/puppeteer"),
            ("Electron", caches + "/electron"), ("electron-builder", caches + "/electron-builder"), ("node-gyp", caches + "/node-gyp"), ("TypeScript", caches + "/typescript"), ("Cypress", caches + "/Cypress"),
            ("Expo", home + "/.expo/ios-simulator-app-cache"), ("Turborepo", caches + "/turborepo"),
        ]
        let running = await commands()
        var items = places.compactMap { name, path in
            folder(.packageCaches, name, "Paquetes", path, cacheUse(path, commands: running).map { .review($0) } ?? .ready)
        }
        // These know which of their files are still in use.
        if let store = await line("pnpm", ["store", "path"]) {
            items.append(SpaceItem(.packageCaches, title: "Store de pnpm", owner: "Paquetes", paths: [], action: .command("pnpm", ["store", "prune"]), verdict: .review("Quita lo que no esté enlazado a un proyecto"), key: store))
        }
        if let cache = await line("uv", ["cache", "dir"]), Disk.exists(cache) {
            items.append(SpaceItem(.packageCaches, title: "uv", owner: "Paquetes", paths: [cache], action: .command("uv", ["cache", "clean"])))
        }
        // Its files are read-only, so its own command has to do it.
        if let modules = await line("go", ["env", "GOMODCACHE"]), Disk.exists(modules) {
            items.append(SpaceItem(.packageCaches, title: "Módulos de Go", owner: "Paquetes", paths: [modules], action: .command("go", ["clean", "-modcache"])))
        }
        return items
    }

    /// Every open process with its arguments.
    private static func commands() async -> String { await Shell.run("ps", ["-Axww", "-o", "args="], seconds: 15).output }

    /// Who would break without a cache: something that runs from it, or a tool
    /// that is reading its packages.
    static func cacheUse(_ path: String, commands: String) -> String? {
        let lines = commands.split(separator: "\n")
        if lines.contains(where: { $0.contains(path + "/") }) { return "Algo que está abierto la usa ahora" }
        let programs = Set(lines.compactMap { $0.split(separator: " ").first?.split(separator: "/").last.map(String.init) })
        let tools: [(String, String, [String])] = [("/.cargo/", "Rust", ["cargo", "rustc"]), ("/org.swift.swiftpm", "Swift", ["xcodebuild", "swift-build", "swift-frontend"])]
        for (part, name, uses) in tools where path.contains(part) && !programs.isDisjoint(with: uses) { return "\(name) está compilando" }
        if path.contains("/.gradle/") || path.contains("/.m2/"), commands.contains("GradleDaemon") { return "Gradle está prendido" }
        return nil
    }

    private static func line(_ tool: String, _ arguments: [String]) async -> String? {
        let result = await Shell.run(tool, arguments, in: home, seconds: 10)
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isGood && text.hasPrefix("/") ? text : nil
    }

    // MARK: Docker

    nonisolated private struct DockerUse: Decodable { let Kind: String?; let `Type`: String; let Reclaimable: String }

    private static func docker() async -> [SpaceItem] {
        let result = await Shell.run("docker", ["system", "df", "--format", "json"], seconds: 15)
        guard result.isGood else { return [] }
        let uses = result.output.split(separator: "\n").compactMap { try? JSONDecoder().decode(DockerUse.self, from: Data($0.utf8)) }
        func item(_ type: String, _ title: String, _ arguments: [String], _ why: String) -> SpaceItem? {
            guard let use = uses.first(where: { $0.Type == type }), let bytes = dockerBytes(use.Reclaimable), bytes > 0 else { return nil }
            return SpaceItem(.docker, title: title, owner: "Docker", paths: [], action: .command("docker", arguments), verdict: .review(why), size: DiskSize(used: bytes, freed: bytes))
        }
        return [item("Build Cache", "Caché de construcción", ["builder", "prune", "--all", "--force"], "La siguiente construcción tarda más"),
                item("Images", "Imágenes sin contenedor", ["image", "prune", "--all", "--force"], "Hay que descargarlas otra vez")].compactMap(\.self)
    }

    /// "1.2GB (45%)" as Docker writes it.
    static func dockerBytes(_ text: String) -> Int64? {
        guard let match = text.firstMatch(of: /^([\d.]+)\s*([kMGT]?B)/), let value = Double(match.1) else { return nil }
        let units: [Substring: Double] = ["B": 1, "kB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12]
        return units[match.2].map { Int64(value * $0) }
    }

    // MARK: Models and agents

    nonisolated private struct LocalModels: Decodable {
        nonisolated struct Model: Decodable { let id: String; let name: String; let path: String; let downloaded: Int64?; let downloading: Bool? }
        let `default`: String?
        let running: String?
        let models: [Model]
    }

    @Sendable private static func models() async -> [SpaceItem] {
        var items: [SpaceItem] = []
        let own = await Shell.run("ai", ["models", "--json"], seconds: 15)
        if let data = try? JSONDecoder().decode(LocalModels.self, from: Data(own.output.utf8)) {
            items += data.models.filter { ($0.downloaded ?? 0) > 0 && Disk.exists($0.path) }.map { model in
                let verdict: SpaceItem.Verdict = model.id == data.running ? .keep("Está prendido") : model.downloading == true ? .keep("Se está descargando") : .review(model.id == data.default ? "Es el que usas siempre" : "Pesa mucho para descargarlo otra vez")
                return SpaceItem(.models, title: model.name, owner: "ai", paths: [model.path], action: .command("ai", ["rm", model.id]), verdict: verdict)
            }
        }
        let review = SpaceItem.Verdict.review("Pesa mucho para descargarlo otra vez")
        let hub = home + "/.cache/huggingface/hub"
        items += children(of: hub).filter { $0.name.hasPrefix("models--") || $0.name.hasPrefix("datasets--") }.map {
            SpaceItem(.models, title: $0.name.split(separator: "--").dropFirst().joined(separator: "/"), owner: "Hugging Face", paths: ["\(hub)/\($0.name)"], action: .delete, verdict: review, lastUsed: $0.modified)
        }
        items += [folder(.models, "Todos los de Ollama", "Ollama", home + "/.ollama/models", review)].compactMap(\.self)
        for place in [home + "/.lmstudio/models", home + "/.cache/lm-studio/models"] {
            items += children(of: place).flatMap { maker in
                children(of: "\(place)/\(maker.name)").map { SpaceItem(.models, title: "\(maker.name)/\($0.name)", owner: "LM Studio", paths: ["\(place)/\(maker.name)/\($0.name)"], action: .delete, verdict: review, lastUsed: $0.modified) }
            }
        }
        return items
    }

    /// Old conversations, each with its own folder. Never the memory next to them.
    @Sendable private static func agents() async -> [SpaceItem] {
        let base = home + "/.claude/projects", limit = Date.now.addingTimeInterval(-30 * 86400)
        return children(of: base).isEmpty ? [] : (Disk.entries(of: base) ?? []).filter { $0.kind == .folder }.compactMap { project in
            let folder = "\(base)/\(project.name)"
            let entries = Disk.entries(of: folder) ?? []
            let old = entries.filter { $0.kind == .file && $0.name.hasSuffix(".jsonl") && $0.modified < limit }
            guard !old.isEmpty else { return nil }
            let folders = Set(entries.filter { $0.kind == .folder }.map(\.name))
            let paths = old.flatMap { file -> [String] in
                let session = (file.name as NSString).deletingPathExtension
                return ["\(folder)/\(file.name)"] + (folders.contains(session) ? ["\(folder)/\(session)"] : [])
            }
            let name = project.name.replacing(home.replacing("/", with: "-"), with: "").trimmingCharacters(in: ["-"])
            return SpaceItem(.agents, title: name.isEmpty ? "Carpeta personal" : name, owner: "Claude Code", paths: paths, action: .trash,
                             verdict: .review(old.count == 1 ? "1 sesión de hace más de 30 días" : "\(old.count) sesiones de hace más de 30 días"), lastUsed: old.map(\.modified).max(), key: folder)
        }
    }

    // MARK: The Mac

    private static let toolCaches: Set = ["Yarn", "pnpm", "deno", "composer", "CocoaPods", "org.swift.swiftpm", "pip", "pypoetry", "Homebrew", "go-build", "ms-playwright", "electron", "electron-builder", "node-gyp",
                                          "typescript", "Cypress", "turborepo", "com.apple.dt.Xcode", "uv", "CloudKit", "com.apple.HomeKit", "com.apple.Safari"]

    private static func appCaches() -> [SpaceItem] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier).map { $0.lowercased() })
        return children(of: library + "/Caches").filter { $0.kind == .folder && !toolCaches.contains($0.name) && !$0.name.hasPrefix("com.apple.") && $0.name != Bundle.main.bundleIdentifier }.map { entry in
            let isOpen = running.contains(entry.name.lowercased())
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.name)?.deletingPathExtension().lastPathComponent
            return SpaceItem(.appCaches, title: app ?? entry.name, owner: "Apps", paths: ["\(library)/Caches/\(entry.name)"], action: .delete, verdict: .review(isOpen ? "La app está abierta: ciérrala antes" : "La app la crea otra vez"), lastUsed: entry.modified)
        }
    }

    private static func personal() -> [SpaceItem] {
        let logs = children(of: library + "/Logs").map { SpaceItem(.logs, title: $0.name, owner: "Registros", paths: ["\(library)/Logs/\($0.name)"], action: .delete, lastUsed: $0.modified) }
        let aerials = folder(.aerials, "Videos descargados", "macOS", library + "/Application Support/com.apple.wallpaper/aerials/videos")
        let installers = children(of: home + "/Downloads").filter { ["dmg", "pkg", "xip", "ipa", "apk", "aab", "iso"].contains(($0.name as NSString).pathExtension.lowercased()) }.map {
            SpaceItem(.installers, title: $0.name, owner: "Descargas", paths: ["\(home)/Downloads/\($0.name)"], action: .trash, verdict: .review("Está en tus descargas"), lastUsed: $0.modified)
        }
        let copies = library + "/Application Support/MobileSync/Backup"
        let backups = children(of: copies).filter { $0.kind == .folder }.map { entry in
            let info = NSDictionary(contentsOfFile: "\(copies)/\(entry.name)/Info.plist")
            return SpaceItem(.backups, title: info?["Device Name"] as? String ?? entry.name, owner: "Respaldos", paths: ["\(copies)/\(entry.name)"], action: .trash, verdict: .review("Es la copia de un dispositivo"), lastUsed: info?["Last Backup Date"] as? Date ?? entry.modified)
        }
        let trash = Disk.entries(of: home + "/.Trash")?.filter { $0.name != ".DS_Store" } ?? []
        let bin = trash.isEmpty ? [] : [SpaceItem(.trash, title: "Vaciar la Papelera", owner: "macOS", paths: trash.map { "\(home)/.Trash/\($0.name)" }, action: .emptyTrash, verdict: .review(trash.count == 1 ? "1 cosa, y ya no vuelve" : "\(trash.count) cosas, y ya no vuelven"), key: "papelera")]
        return logs + [aerials].compactMap(\.self) + installers + backups + bin
    }

    @Sendable private static func snapshots() async -> [SpaceItem] {
        let result = await Shell.run("tmutil", ["listlocalsnapshots", "/"], seconds: 15)
        let count = result.output.split(separator: "\n").count { $0.contains("com.apple.TimeMachine") }
        guard count > 0 else { return [] }
        return [SpaceItem(.snapshots, title: count == 1 ? "1 copia local" : "\(count) copias locales", owner: "macOS", paths: [], action: .command("tmutil", ["thinlocalsnapshots", "/", "999999999999", "4"]), verdict: .review("Se sabe cuánto libera al terminar"))]
    }

    // MARK: Apps

    /// Installed apps with what they left in the Library, matched by their exact identifier.
    static func apps() async -> [SpaceItem] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return installed().compactMap { path in
            guard let id = Bundle(url: URL(filePath: path))?.bundleIdentifier else { return nil }
            let used = MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            let isSystem = path.hasPrefix("/System/"), isApple = id.hasPrefix("com.apple.")
            let verdict: SpaceItem.Verdict = isSystem ? .keep("macOS no deja quitarla") : id == "com.alfonsobries.mac" ? .keep("Es esta app") : running.contains(id) ? .keep("Está abierta")
                : .review(used == nil ? "No se sabe cuándo la abriste" : "La abriste \(SpaceText.age(used))")
            // Apple's share folders with each other, so only the app itself goes.
            return SpaceItem(.apps, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, owner: isSystem ? "Vienen con macOS" : isApple ? "De Apple" : "Instaladas",
                             paths: [path] + (isApple ? [] : leftovers(of: id)), action: .trash, verdict: verdict, lastUsed: used)
        }
    }

    /// Some come inside a folder of their own, next to their uninstaller.
    private static func installed() -> [String] {
        ["/Applications", home + "/Applications", "/System/Applications"].flatMap { folder in
            children(of: folder).filter { $0.kind == .folder }.flatMap { entry -> [String] in
                let path = folder + "/" + entry.name
                if entry.name.hasSuffix(".app") { return [path] }
                return children(of: path).filter { $0.kind == .folder && $0.name.hasSuffix(".app") }.map { path + "/" + $0.name }
            }
        } + ["/System/Cryptexes/App/System/Applications/Safari.app"].filter(Disk.exists)
    }

    private static func leftovers(of id: String) -> [String] {
        ["Application Support/\(id)", "Caches/\(id)", "Containers/\(id)", "HTTPStorages/\(id)", "WebKit/\(id)", "Logs/\(id)", "Preferences/\(id).plist", "Saved Application State/\(id).savedState", "LaunchAgents/\(id).plist"]
            .map { library + "/" + $0 }.filter(Disk.exists)
    }
}
