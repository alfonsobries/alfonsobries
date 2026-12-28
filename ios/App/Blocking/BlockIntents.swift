import AppIntents
import Foundation

/// The buttons of the blocking widget. Only the app may touch the shields, and
/// the system runs a `LiveActivityIntent` in the app instead of in the widget.
struct BlockGroupIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Bloquear un grupo"
    static let isDiscoverable = false

    @Parameter(title: "Grupo") var group: String
    @Parameter(title: "Minutos") var minutes: Int

    init() {}
    init(group: UUID, minutes: Int) {
        self.group = group.uuidString
        self.minutes = minutes
    }

    func perform() async throws -> some IntentResult {
        #if WIDGET
        BlockBoard.say("Abre Bloqueo para hacerlo.")
        #else
        if let id = UUID(uuidString: group), let problem = Blocking.block(id, minutes: minutes) { BlockBoard.say(problem) }
        #endif
        return .result()
    }
}

struct AskForGroupIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pedir tiempo para un grupo"
    static let isDiscoverable = false

    @Parameter(title: "Grupo") var group: String
    @Parameter(title: "Minutos") var minutes: Int

    init() {}
    init(group: UUID, minutes: Int) {
        self.group = group.uuidString
        self.minutes = minutes
    }

    func perform() async throws -> some IntentResult {
        #if WIDGET
        BlockBoard.say("Abre Bloqueo para hacerlo.")
        #else
        guard let id = UUID(uuidString: group), let blocked = Blocking.load().groups.first(where: { $0.id == id }) else { return .result() }
        do {
            _ = try await Unlocks.request(group: blocked.name, name: nil, application: nil, domain: nil, minutes: minutes, wholeGroup: id)
        } catch let Unlocks.Failure.refused(message) {
            BlockBoard.say(message)
        } catch {
            BlockBoard.say("No se pudo enviar.")
        }
        #endif
        return .result()
    }
}
