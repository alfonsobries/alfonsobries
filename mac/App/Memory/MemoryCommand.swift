import Foundation

/// What uses the memory, from the terminal.
nonisolated enum MemoryCommand {
    static let help = """
    memoria                         qué está abierto, quién lo usa y qué sobra
    memoria cerrar                  ver qué se cerraría; con --si, cerrarlo
    memoria detalle <id>            procesos, carpeta, puertos y sesión de uno

      --solo <tipo,tipo>            solo esos tipos
      --proyecto <texto>            solo lo de los proyectos que lo tengan en su ruta
      --elegir <id>                 agrega uno que pide revisión (se puede repetir)
      --json                        para programas
      --si                          cierra de verdad

    Tipos: \(MemoryItem.Kind.allCases.map(\.rawValue).joined(separator: ", "))
    """

    struct Options: Equatable {
        enum Verb: String { case list = "lista", close = "cerrar", detail = "detalle", help = "ayuda" }

        var verb = Verb.list
        var kinds = Set(MemoryItem.Kind.allCases)
        var project: String?
        var chosen: Set<String> = []
        var isJSON = false
        var isSure = false

        init(_ arguments: [String]) throws {
            var rest = arguments[...]
            func value(_ name: String) throws -> String {
                guard let value = rest.popFirst(), !value.hasPrefix("--") else { throw SpaceCommand.Problem("Falta el valor de \(name).") }
                return value
            }
            while let argument = rest.popFirst() {
                switch argument {
                case "--solo":
                    kinds = try Set(value(argument).split(separator: ",").map { name in
                        guard let kind = MemoryItem.Kind(rawValue: String(name)) else { throw SpaceCommand.Problem("No conozco el tipo \(name).") }
                        return kind
                    })
                case "--proyecto": project = try value(argument)
                case "--elegir": try chosen.insert(value(argument))
                case "--json": isJSON = true
                case "--si": isSure = true
                case "--ayuda", "-h", "--help": verb = .help
                default:
                    guard let given = Verb(rawValue: argument) else { throw SpaceCommand.Problem("No conozco \(argument). Prueba memoria ayuda.") }
                    verb = given
                    if given == .detail { chosen = try [value(argument)] }
                }
            }
        }

        func wants(_ item: MemoryItem) -> Bool {
            kinds.contains(item.kind) && (project.map { (item.folder ?? "").localizedCaseInsensitiveContains($0) } ?? true)
        }
    }

    static func run(_ arguments: [String]) async -> Int32 {
        do {
            let options = try Options(arguments)
            if options.verb == .help { print(help); return 0 }
            let items = await MemoryScan.run().filter(options.wants)
            switch options.verb {
            case .help: break
            case .list: try show(items, options)
            case .detail:
                guard let item = items.first(where: { options.chosen.contains($0.id) }) else { throw SpaceCommand.Problem("No se encontró. Los ids salen en memoria lista.") }
                try printJSON(item)
            case .close: return await close(items, options)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 64
        }
    }

    private static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    private static func line(_ item: MemoryItem) -> String {
        let size = SpaceText.bytes(item.memory)
        return "\(String(repeating: " ", count: max(0, 9 - size.count)))\(size)  \(item.title)\(item.detail.isEmpty ? "" : "  \(item.detail)")\(item.note.map { "  (\($0))" } ?? "")  [\(item.id)]"
    }

    private static func show(_ items: [MemoryItem], _ options: Options) throws {
        let status = MemoryStatus.read()
        if options.isJSON {
            nonisolated struct Row: Encodable { let id, kind, title, state: String; let note, folder, session: String?; let memory: Int64; let since: Date; let ports: [Int]; let command: String; let processes: Int }
            nonisolated struct Page: Encodable { let status: MemoryStatus; let items: [Row] }
            return try printJSON(Page(status: status, items: items.map { Row(id: $0.id, kind: $0.kind.rawValue, title: $0.title, state: $0.state, note: $0.note, folder: $0.folder, session: $0.session, memory: $0.memory, since: $0.since, ports: $0.ports, command: $0.command, processes: $0.members.count) }))
        }
        print("Memoria: \(status.title). \(SpaceText.bytes(status.used)) de \(SpaceText.bytes(status.total)) en uso y \(SpaceText.bytes(status.swap)) en el disco")
        let groups: [(String, (MemoryItem) -> Bool)] = [("Sobra", \.isReady), ("Por revisar", { $0.canChoose && !$0.isReady }), ("En uso", { !$0.canChoose })]
        for (title, belongs) in groups {
            let mine = items.filter(belongs)
            if mine.isEmpty { continue }
            print("\n\(title): \(SpaceText.bytes(mine.reduce(0) { $0 + $1.memory }))")
            for item in mine { print(line(item)) }
        }
    }

    private static func close(_ items: [MemoryItem], _ options: Options) async -> Int32 {
        let picked = items.filter { options.chosen.isEmpty ? $0.isReady : options.chosen.contains($0.id) }
        for id in options.chosen where !items.contains(where: { $0.id == id }) { print("No se encontró \(id)") }
        for item in picked where !item.canChoose { print("Se queda \(item.title): \(item.note ?? "")") }
        let ready = picked.filter(\.canChoose)
        guard options.isSure else {
            for item in ready { print(line(item)) }
            print("\n\(ready.count) cosas, \(SpaceText.bytes(ready.reduce(0) { $0 + $1.memory })). No se cerró nada: agrega --si para cerrarlas.")
            return 0
        }
        var failed = 0, freed: Int64 = 0
        for item in ready {
            if let problem = await MemoryCloser.close(item) { failed += 1; print("No se pudo \(item.title): \(problem)") } else { freed += item.memory; print("Cerrado  \(item.title)  \(SpaceText.bytes(item.memory))") }
        }
        let status = MemoryStatus.read()
        print("\nSe cerraron \(ready.count - failed), que usaban \(SpaceText.bytes(freed)). Memoria: \(status.title), \(SpaceText.bytes(status.swap)) en el disco")
        return failed == 0 ? 0 : 1
    }
}
