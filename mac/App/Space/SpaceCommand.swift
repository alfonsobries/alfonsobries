import Foundation

/// The same cleanup from the terminal: a screen to choose by hand, and plain
/// text or JSON for scripts and agents.
nonisolated enum SpaceCommand {
    static let help = """
    espacio                         elegir con el teclado
    espacio lista                   ver todo sin borrar nada
    espacio borrar                  ver qué se borraría; con --si, borrarlo
    espacio historial               lo que ya se limpió

      --solo <tipo,tipo>            solo esos tipos
      --elegir <ruta>               agrega algo que pide revisión (se puede repetir)
      --en <carpeta>                busca solo en esa carpeta, sin lo de la Mac
      --json                        para programas
      --si                          borra de verdad

    Tipos: \(SpaceKind.allCases.filter { $0 != .files }.map(\.rawValue).joined(separator: ", "))
    """

    struct Options: Equatable {
        enum Verb: String { case choose, list = "lista", clean = "borrar", history = "historial", help = "ayuda" }

        var verb = Verb.choose
        var kinds = Set(SpaceKind.allCases).subtracting([.files])
        var chosen: Set<String> = []
        var root: String?
        var isJSON = false
        var isSure = false

        init(_ arguments: [String]) throws {
            var rest = arguments[...]
            func value(_ name: String) throws -> String {
                guard let value = rest.popFirst(), !value.hasPrefix("--") else { throw Problem("Falta el valor de \(name).") }
                return value
            }
            while let argument = rest.popFirst() {
                switch argument {
                case "--solo":
                    let names = try value(argument).split(separator: ",").map(String.init)
                    kinds = try Set(names.map { name in
                        guard let kind = SpaceKind(rawValue: name), kind != .files else { throw Problem("No conozco el tipo \(name).") }
                        return kind
                    })
                case "--elegir": try chosen.insert(Self.absolute(value(argument)))
                case "--en":
                    let folder = try Self.absolute(value(argument))
                    guard Disk.isFolder(folder) else { throw Problem("No es una carpeta: \(folder)") }
                    root = folder
                case "--json": isJSON = true
                case "--si": isSure = true
                case "--ayuda", "-h", "--help": verb = .help
                default:
                    guard let given = Verb(rawValue: argument), given != .choose else { throw Problem("No conozco \(argument). Prueba espacio ayuda.") }
                    verb = given
                }
            }
        }

        private static func absolute(_ path: String) -> String {
            if path.contains(":"), SpaceKind(rawValue: String(path.prefix { $0 != ":" })) != nil { return path }
            return URL(filePath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
        }
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func run(_ arguments: [String]) async -> Int32 {
        do {
            let options = try Options(arguments)
            switch options.verb {
            case .help: print(help)
            case .history: try history(options)
            case .choose where isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1: return await SpaceTerminal(options: options).run()
            case .choose, .list: try show(await find(options), options)
            case .clean: return try await clean(options)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 64
        }
    }

    static func events(_ options: Options) -> AsyncStream<SpaceEvent> {
        SpaceScan.run(roots: options.root.map { [$0] } ?? SpaceRoots.all, kinds: options.kinds, includesMac: options.root == nil)
    }

    private static func find(_ options: Options) async -> [SpaceItem] {
        var items: [String: SpaceItem] = [:]
        for await event in events(options) {
            switch event {
            case let .found(item): items[item.id] = item
            case let .gone(id): items[id] = nil
            case .ended: break
            }
        }
        return items.values.sorted { ($0.freed, $1.id) > ($1.freed, $0.id) }
    }

    // MARK: Text

    private static func line(_ item: SpaceItem) -> String {
        let size = item.size.map { SpaceText.bytes($0.freed) } ?? "?"
        let shared = item.size?.isShared == true ? "  ocupa \(SpaceText.bytes(item.size?.used ?? 0)) que comparte" : ""
        return "\(String(repeating: " ", count: max(0, 10 - size.count)))\(size)  \(item.place)\(item.note.map { "  (\($0))" } ?? "")\(shared)"
    }

    private static func show(_ items: [SpaceItem], _ options: Options) throws {
        if options.isJSON { return try printJSON(items) }
        if items.isEmpty { return print("No hay nada que limpiar.") }
        let groups: [(String, (SpaceItem) -> Bool)] = [("Listo para limpiar", \.isReady), ("Por revisar", { $0.canChoose && !$0.isReady }), ("Se queda", { !$0.canChoose })]
        for (title, belongs) in groups {
            let mine = items.filter(belongs)
            if mine.isEmpty { continue }
            print("\n\(title): \(SpaceText.bytes(mine.freed))")
            for kind in SpaceKind.allCases {
                let some = mine.filter { $0.kind == kind }
                if some.isEmpty { continue }
                print("  \(kind.title) [\(kind.rawValue)]")
                for item in some { print("  " + line(item)) }
            }
        }
        print("\nLibre ahora: \(SpaceText.bytes(Disk.space().free))")
    }

    private static func printJSON(_ items: [SpaceItem]) throws {
        nonisolated struct Row: Encodable { let id, kind, title, owner, state: String; let note: String?; let paths: [String]; let frees, uses: Int64; let lastUsed: Date?; let goesToTrash: Bool }
        nonisolated struct Page: Encodable { let free, total: Int64; let items: [Row] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let space = Disk.space()
        let rows = items.map { Row(id: $0.id, kind: $0.kind.rawValue, title: $0.title, owner: $0.owner, state: $0.isReady ? "ready" : $0.canChoose ? "review" : "keep", note: $0.note, paths: $0.paths, frees: $0.freed, uses: $0.size?.used ?? 0, lastUsed: $0.lastUsed, goesToTrash: $0.goesToTrash) }
        print(String(decoding: try encoder.encode(Page(free: space.free, total: space.total, items: rows)), as: UTF8.self))
    }

    private static func clean(_ options: Options) async throws -> Int32 {
        let found = await find(options)
        func isNamed(_ item: SpaceItem) -> Bool { options.chosen.contains(item.id) || item.path.map(options.chosen.contains) == true }
        // Naming something means only that.
        let items = found.filter { options.chosen.isEmpty ? $0.isReady : isNamed($0) }
        let kept = items.filter { !$0.canChoose }
        for item in kept { print("Se queda \(item.place): \(item.note ?? "")") }
        let missing = options.chosen.filter { name in !found.contains { $0.id == name || $0.path == name } }
        for name in missing { print("No se encontró \(name)") }
        let ready = items.filter(\.canChoose)
        guard options.isSure else {
            for item in ready { print(line(item)) }
            print("\n\(ready.count) cosas, \(SpaceText.bytes(ready.freed)). No se borró nada: agrega --si para borrarlas.")
            return missing.isEmpty && kept.isEmpty ? 0 : 1
        }
        let before = Disk.unused()
        var failed = 0
        for item in SpaceItem.inOrder(ready) {
            let outcome = await SpaceCleaner().clean(item)
            if let problem = outcome.problem { failed += 1; print("No se pudo \(item.place): \(problem)") } else { print("\(item.goesToTrash ? "A la Papelera" : "Borrado")  \(item.place)") }
        }
        print("\nSe liberaron \(SpaceText.bytes(max(0, Disk.unused() - before))). Libre ahora: \(SpaceText.bytes(Disk.space().free))")
        return failed == 0 && missing.isEmpty && kept.isEmpty ? 0 : 1
    }

    private static func history(_ options: Options) throws {
        let records = SpaceHistory().load()
        if options.isJSON {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            return print(String(decoding: try encoder.encode(records), as: UTF8.self))
        }
        if records.isEmpty { return print("Todavía no se limpia nada.") }
        for record in records.suffix(40) { print("\(record.date.formatted(.iso8601.year().month().day()))  \(record.trashed.isEmpty ? SpaceText.bytes(record.freed) : "Papelera")  \(record.path.map(SpaceText.path) ?? record.title)") }
        print("\nEn total: \(SpaceText.bytes(records.reduce(0) { $0 + $1.freed }))")
    }
}
