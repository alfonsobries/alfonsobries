import AppIntents
import UIKit

/// The small apps as the system knows them: in its search, in Shortcuts and
/// for Siri.
nonisolated struct MiniAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let defaultQuery = MiniAppQuery()

    let id: String
    let name: String
    private let icon: Data?
    private let keywords: [String]

    @MainActor init(_ app: MiniApp) {
        (id, name, keywords) = (app.rawValue, app.name, app.keywords)
        icon = UIImage(resource: app.icon).preparingThumbnail(of: CGSize(width: 120, height: 120))?.pngData()
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: icon.map { .init(data: $0) }, synonyms: keywords.map { "\($0)" })
    }
}

nonisolated struct MiniAppQuery: EnumerableEntityQuery {
    @MainActor func allEntities() async -> [MiniAppEntity] { MiniApp.available(to: Session.shared.person?.member).map { MiniAppEntity($0) } }
    func entities(for ids: [String]) async -> [MiniAppEntity] { await allEntities().filter { ids.contains($0.id) } }
    func suggestedEntities() async -> [MiniAppEntity] { await allEntities() }
}

struct OpenMiniApp: OpenIntent {
    static let title: LocalizedStringResource = "Abrir una app de la casa"
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "App") var target: MiniAppEntity

    @MainActor func perform() async throws -> some IntentResult {
        if let app = MiniApp(rawValue: target.id) { Router.shared.show(app) }
        return .result()
    }
}

struct AlfonsoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenMiniApp(), phrases: ["Abre \(\.$target) en \(.applicationName)", "\(\.$target) en \(.applicationName)"], shortTitle: "Abrir app", systemImageName: "square.grid.2x2.fill")
    }
}
