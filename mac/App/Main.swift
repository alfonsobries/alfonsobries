import SwiftUI

@main
enum Main {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // The system adds its own, which start with one dash.
        if let first = arguments.first, first.hasPrefix("--") { exit(BlockCommand.run(arguments)) }
        AlfonsoMacApp.main()
    }
}

struct AlfonsoMacApp: App {
    @State private var blocking: BlockGuard

    init() {
        let blocking = BlockGuard()
        // Unit tests run inside the app and must not touch this Mac's browsers.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            blocking.start()
            Session.shared.restore()
        }
        _blocking = State(initialValue: blocking)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(blocking: blocking, session: .shared)
        } label: {
            Image("MenuIcon")
                .accessibilityLabel(blocking.blockedGroups.isEmpty ? "Alfonso" : "Alfonso, bloqueo activo")
        }
        .menuBarExtraStyle(.window)

        Window("Bloqueo", id: "bloqueo") { GroupsWindow(blocking: blocking) }
            .defaultSize(width: 760, height: 560)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}
