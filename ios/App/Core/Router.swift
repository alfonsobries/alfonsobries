import Foundation

/// Where the app is. Notifications, labels and links all land here.
@Observable
final class Router {
    static let shared = Router()

    enum Tab: Hashable { case chat, apps }

    var tab: Tab = .chat
    var app: MiniApp?
    /// A scanned box waiting for Cajas to open it.
    var boxToken: String?
    var isShowingSettings = false

    func reset() {
        tab = .chat
        app = nil
        boxToken = nil
        isShowingSettings = false
    }

    func open(_ url: URL) {
        if let token = Self.boxToken(in: url) {
            boxToken = token
            show(.boxes)
            return
        }

        guard url.scheme == "alfonsobries" else { return }

        if url.host() == "machine" {
            Machine.shared.pair(with: url)
            return
        }

        if let app = MiniApp(rawValue: url.host() ?? "") { show(app) }
    }

    func show(_ app: MiniApp) {
        tab = .apps
        self.app = app
    }

    static func boxToken(in url: URL) -> String? {
        guard url.scheme == "https", url.host() == Config.labelsHost else { return nil }
        let parts = url.pathComponents
        return parts.count == 3 && parts[1] == "b" ? parts[2] : nil
    }
}
