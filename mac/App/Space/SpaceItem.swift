import Foundation

/// Every kind of thing that can be cleaned. The raw values are what the command
/// line takes.
nonisolated enum SpaceKind: String, Codable, CaseIterable, Sendable {
    case worktrees
    case nodeModules = "node-modules", composerVendor = "composer-vendor", cocoapods, buildOutput = "native-builds"
    case rustTargets = "rust-targets", pythonEnvs = "python-envs", caches
    case derivedData = "xcode-derived-data", archives = "xcode-archives", deviceSupport = "xcode-device-support"
    case simulators, simulatorsUnavailable = "simulator-unavailable", simulatorRuntimes = "simulator-runtimes"
    case android, packageCaches = "package-caches", docker, models = "ai-models", agents = "agent-sessions"
    case appCaches = "app-caches", logs, aerials, installers, backups, snapshots, trash
    case apps, files

    enum Section: String, CaseIterable, Sendable { case worktrees, projects, tools, mac, apps, files }

    var section: Section {
        switch self {
        case .worktrees: .worktrees
        case .nodeModules, .composerVendor, .cocoapods, .buildOutput, .rustTargets, .pythonEnvs, .caches: .projects
        case .derivedData, .archives, .deviceSupport, .simulators, .simulatorsUnavailable, .simulatorRuntimes, .android, .packageCaches, .docker, .models, .agents: .tools
        case .appCaches, .logs, .aerials, .installers, .backups, .snapshots, .trash: .mac
        case .apps: .apps
        case .files: .files
        }
    }

    var title: String {
        switch self {
        case .worktrees: "Worktrees"
        case .nodeModules: "node_modules"
        case .composerVendor: "vendor de Composer"
        case .cocoapods: "Pods"
        case .buildOutput: "Compilaciones"
        case .rustTargets: "target de Rust"
        case .pythonEnvs: "Entornos de Python"
        case .caches: "Cachés del proyecto"
        case .derivedData: "DerivedData de Xcode"
        case .archives: "Archives de Xcode"
        case .deviceSupport: "Símbolos de dispositivos"
        case .simulators: "Simuladores"
        case .simulatorsUnavailable: "Simuladores inservibles"
        case .simulatorRuntimes: "Sistemas de simulador"
        case .android: "Android"
        case .packageCaches: "Cachés de paquetes"
        case .docker: "Docker"
        case .models: "Modelos de IA"
        case .agents: "Sesiones de agentes"
        case .appCaches: "Cachés de apps"
        case .logs: "Registros"
        case .aerials: "Fondos en video"
        case .installers: "Instaladores"
        case .backups: "Respaldos de iPhone"
        case .snapshots: "Copias locales de Time Machine"
        case .trash: "Papelera"
        case .apps: "Apps"
        case .files: "Archivos"
        }
    }

    /// What it takes to have it again.
    var comesBack: String {
        switch self {
        case .worktrees: "La rama se queda en el repositorio. Vuelve con git worktree add."
        case .nodeModules: "Vuelve con pnpm install, npm install o yarn."
        case .composerVendor: "Vuelve con composer install."
        case .cocoapods: "Vuelve con pod install."
        case .buildOutput, .rustTargets: "Vuelve al compilar."
        case .pythonEnvs: "Vuelve al crear el entorno e instalar sus paquetes."
        case .caches: "Se crea sola en la siguiente corrida."
        case .derivedData: "Xcode lo crea otra vez; la primera compilación tarda más."
        case .archives: "No vuelve: hay que compilar de nuevo, y sus símbolos sirven para leer errores de esa versión."
        case .deviceSupport: "Xcode lo copia al conectar el dispositivo."
        case .simulators: "Se borra con las apps y los datos que tenga. Se crea otro en Xcode."
        case .simulatorsUnavailable: "Son de sistemas que ya no están instalados."
        case .simulatorRuntimes: "Se descarga otra vez desde los ajustes de Xcode."
        case .android: "Se descarga o se crea otra vez en Android Studio."
        case .packageCaches: "Los paquetes se descargan otra vez al instalar."
        case .docker: "Las imágenes se descargan o se construyen otra vez. Los volúmenes no se tocan."
        case .models: "Hay que descargarlo otra vez."
        case .agents: "Son conversaciones de hace más de 30 días. La memoria de cada proyecto no se toca."
        case .appCaches: "La app lo crea otra vez. Conviene cerrarla antes."
        case .logs: "Solo sirven para revisar errores pasados."
        case .aerials: "macOS los descarga si el fondo los necesita."
        case .installers: "Se descargan otra vez."
        case .backups: "No vuelve: es la copia de tu iPhone o iPad en esta Mac."
        case .snapshots: "macOS las borra solo cuando falta espacio."
        case .trash: "No vuelve."
        case .apps: "Se instala otra vez. Sus datos van a la Papelera con ella."
        case .files: "Está en la Papelera hasta que la vacíes."
        }
    }
}

nonisolated struct SpaceItem: Codable, Identifiable, Equatable, Sendable {
    enum Action: Codable, Equatable, Sendable {
        /// Gone at once: it can be made again.
        case delete
        case trash
        /// `git worktree remove`, from the repository that owns it.
        case worktree(repository: String)
        case command(String, [String])
        case emptyTrash
    }

    enum Verdict: Codable, Equatable, Sendable {
        /// Nothing is lost, and nobody is using it.
        case ready
        /// Only by choosing it by hand.
        case review(String)
        /// It can't be chosen: something would be lost or break.
        case keep(String)
    }

    let id: String
    let kind: SpaceKind
    var title: String
    /// The project, tool or app it belongs to.
    var owner: String
    var paths: [String]
    var action: Action
    var verdict: Verdict
    var size: DiskSize?
    var lastUsed: Date?
    /// The checkout it is in, to tie a worktree with what is heavy in it.
    var checkout: String?

    init(_ kind: SpaceKind, title: String, owner: String, paths: [String], action: Action, verdict: Verdict = .ready, size: DiskSize? = nil, lastUsed: Date? = nil, checkout: String? = nil, key: String? = nil) {
        id = "\(kind.rawValue):\(key ?? paths.first ?? title)"
        self.kind = kind
        self.title = title
        self.owner = owner
        self.paths = paths
        self.action = action
        self.verdict = verdict
        self.size = size
        self.lastUsed = lastUsed
        self.checkout = checkout
    }

    var isReady: Bool { verdict == .ready }
    var canChoose: Bool { if case .keep = verdict { false } else { true } }
    var note: String? { switch verdict { case .ready: nil; case let .review(why), let .keep(why): why } }
    var freed: Int64 { size?.freed ?? 0 }
    var path: String? { paths.first }
    /// What tells it apart in a list of plain text.
    var place: String {
        if case .command = action { return "\(owner): \(title)" }
        return paths.count == 1 ? SpaceText.path(paths[0]) : "\(owner): \(title)"
    }
    var goesToTrash: Bool { action == .trash }
}

extension Collection<SpaceItem> {
    /// What they give back together: what is inside a chosen worktree counts once.
    nonisolated var freed: Int64 { SpaceItem.inOrder(Array(self)).reduce(0) { $0 + $1.freed } }
}

extension SpaceItem {
    /// A worktree takes what is inside with it, and pnpm only knows what nobody
    /// uses once the rest is gone.
    nonisolated static func inOrder(_ items: [SpaceItem]) -> [SpaceItem] {
        let worktrees = Set(items.filter { $0.kind == .worktrees }.compactMap(\.path))
        func isLate(_ item: SpaceItem) -> Bool { item.kind == .packageCaches && item.paths.isEmpty }
        let left = items.filter { $0.kind == .worktrees || !($0.checkout.map(worktrees.contains) ?? false) }
        return left.filter { !isLate($0) } + left.filter(isLate)
    }
}

nonisolated enum SpaceText {
    static func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .file, allowedUnits: [.mb, .gb, .tb], spellsOutZero: false).locale(Locale(identifier: "es_MX"))) }

    static func path(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func age(_ date: Date?, now: Date = .now) -> String {
        guard let date, date > .distantPast else { return "" }
        let days = Int(now.timeIntervalSince(date) / 86400)
        return switch days {
        case ..<1: "hoy"
        case 1: "ayer"
        case ..<60: "hace \(days) días"
        case ..<365: "hace \(days / 30) meses"
        case ..<730: "hace 1 año"
        default: "hace \(days / 365) años"
        }
    }
}
