import Foundation

/// Loads and frees from the terminal, for scripts and for when the app fails.
/// It prints names and counts, never the sites.
nonisolated enum BlockCommand {
    static let help = """
    --importar <archivo.json>          carga grupos con sus sitios, apps y horarios
    --sitios <grupo> <archivo.txt>     agrega una lista de sitios a un grupo
    --grupos                           dice qué grupos hay
    --adultos <si|no>                  bloquea siempre los sitios para adultos
    --desbloquear                      abre todo y deja de cubrir la pantalla
    --bloquear                         vuelve a poner los horarios
    Con - en lugar del archivo, lee lo que le mandes por la entrada.
    """

    static func run(_ arguments: [String], file: PlanFile = .standard) -> Int32 {
        do {
            switch (arguments.first, arguments.count) {
            case ("--importar", 2):
                let plan = try PlanImport.read(read(arguments[1])).merged(into: file.load())
                try file.save(plan)
                print(summary(plan))
            case ("--sitios", 3):
                var plan = try file.load()
                let sites = try Sites.parse(String(decoding: read(arguments[2]), as: UTF8.self))
                let index = plan.groups.firstIndex { $0.name.localizedCaseInsensitiveCompare(arguments[1]) == .orderedSame }
                var group = index.map { plan.groups[$0] } ?? MacGroup(name: arguments[1])
                let known = Set(group.sites)
                group.sites += sites.filter { !known.contains($0) }
                if let index { plan.groups[index] = group } else { plan.groups.append(group) }
                try file.save(plan)
                print(summary(plan))
            case ("--adultos", 2) where ["si", "no"].contains(arguments[1]):
                var plan = try file.load()
                plan.blocksAdult = arguments[1] == "si"
                try file.save(plan)
                print(plan.blocksAdult ? "Sitios para adultos bloqueados." : "Sitios para adultos abiertos.")
            case ("--grupos", 1):
                print(try summary(file.load()))
            case ("--desbloquear", 1), ("--bloquear", 1):
                var plan = try file.load()
                plan.isEverythingFree = arguments[0] == "--desbloquear"
                try file.save(plan)
                if plan.isEverythingFree {
                    for key in [GymGuard.key, PlantGuard.key] { UserDefaults.standard.set(false, forKey: key) }
                }
                print(plan.isEverythingFree ? "Todo abierto." : "Los horarios mandan otra vez.")
            default:
                print(help)
                return arguments.first == "--ayuda" ? 0 : 64
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            return 1
        }
    }

    private static func read(_ path: String) throws -> Data {
        path == "-" ? FileHandle.standardInput.readDataToEndOfFile() : try Data(contentsOf: URL(filePath: path))
    }

    private static func summary(_ plan: MacPlan) -> String {
        plan.groups.isEmpty ? "No hay grupos." : plan.groups.map { "\($0.name): \($0.sites.count) sitios, \($0.apps.count) apps, \($0.schedule.rules.count) horarios" }.joined(separator: "\n")
    }
}
