import SwiftUI

@main
enum Main {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--espacio" {
            Task { await exit(SpaceCommand.run(Array(arguments.dropFirst()))) }
            dispatchMain()
        }
        if arguments.first == "--memoria" {
            Task { await exit(MemoryCommand.run(Array(arguments.dropFirst()))) }
            dispatchMain()
        }
        // The system adds its own, which start with one dash.
        if let first = arguments.first, first.hasPrefix("--") { exit(BlockCommand.run(arguments)) }
        AlfonsoMacApp.main()
    }
}

/// Nothing quits the app while the screens are covered.
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        GymGuard.shared.isCovering || PlantGuard.shared.isCovering ? .terminateCancel : .terminateNow
    }
}

struct AlfonsoMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var blocking: BlockGuard

    init() {
        let blocking = BlockGuard()
        // Unit tests run inside the app and must not touch this Mac's browsers.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            blocking.start()
            Session.shared.restore()
            GymGuard.shared.start()
            PlantGuard.shared.start()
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

        Window("Espacio", id: "espacio") { SpaceWindow(store: .shared) }
            .defaultSize(width: 1040, height: 700)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}
