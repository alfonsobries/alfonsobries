import Foundation

nonisolated enum Config {
    static let apiURL: URL = {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["API_URL"], let url = URL(string: override) {
            return url
        }
        #endif
        return URL(string: "https://api.alfonsobries.com/api")!
    }()

    static let socketHost = "ws.vexilo.com"
    /// A public identifier: private channels are still authorized by the API.
    static let socketKey = "key-VSrqEvxFytlOSU6pdh7XR3VGd3VMW0fg"
    static let labelsHost = "api.alfonsobries.com"
}
