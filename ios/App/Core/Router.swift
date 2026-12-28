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
    /// A document waiting for Wallet to open it.
    var walletDocumentID: Int?
    /// Groups from a link, waiting for Bloqueo to confirm them.
    var blockingSetup: BlockingSetup?
    /// A request for time, waiting for this parent's answer.
    var unlockRequestID: Int?
    /// Something to ask time for, waiting for Bloqueo to open it.
    var unlockDraft: Unlocks.Draft?
    /// The code of another device asking to sign in.
    var deviceCode: String?
    var isShowingSettings = false

    func reset() {
        tab = .chat
        app = nil
        boxToken = nil
        walletDocumentID = nil
        isShowingSettings = false
    }

    func open(_ url: URL) {
        if let token = Self.boxToken(in: url) {
            boxToken = token
            show(.boxes)
            return
        }

        guard url.scheme == "alfonsobries" else { return }

        if url.host() == "permiso", let id = Int(url.lastPathComponent) {
            unlockRequestID = id
            return
        }

        if let code = Self.deviceCode(in: url) {
            deviceCode = code
            return
        }

        if let setup = BlockingSetup(url: url) {
            blockingSetup = setup
            show(.blocking)
            return
        }

        if url.host() == MiniApp.wallet.rawValue { walletDocumentID = Int(url.lastPathComponent) }

        if let app = MiniApp(rawValue: url.host() ?? "") { show(app) }
    }

    /// What a shield left to ask for, when it opened the app.
    func openShieldDraft() {
        guard let draft = Unlocks.takeDraft() else { return }
        unlockDraft = draft
        show(.blocking)
    }

    func show(_ app: MiniApp) {
        tab = .apps
        self.app = app
    }

    /// `alfonsobries://entrar/<code>`, from the QR code the other device shows.
    static func deviceCode(in url: URL) -> String? {
        guard url.scheme == "alfonsobries", url.host() == "entrar" else { return nil }
        let code = url.lastPathComponent
        return code.count == 8 && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? code.uppercased() : nil
    }

    static func boxToken(in url: URL) -> String? {
        guard url.scheme == "https", url.host() == Config.labelsHost else { return nil }
        let parts = url.pathComponents
        return parts.count == 3 && parts[1] == "b" ? parts[2] : nil
    }
}
