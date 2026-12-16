import SwiftUI

@main
struct AlfonsoWatchApp: App {
    @StateObject private var router = WatchRouter.shared

    init() {
        PhoneLink.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $router.path) {
                ClimateListView()
                    .navigationDestination(for: WatchRoute.self) { route in
                        switch route {
                        case let .climateUnit(id):
                            ClimateUnitView(unitId: id)
                        }
                    }
            }
            .onOpenURL { _ in
                router.path = []
            }
        }
    }
}

enum WatchRoute: Hashable {
    case climateUnit(String)
}

@MainActor
final class WatchRouter: ObservableObject {
    static let shared = WatchRouter()

    @Published var path: [WatchRoute] = []
}
