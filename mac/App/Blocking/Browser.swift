import AppKit
import CoreServices

/// A browser that says which page each tab has and lets it be changed. Asking
/// the browser, and not the network, works the same behind any VPN and lets
/// one tab be covered while the rest keeps going.
nonisolated struct Browser: Hashable, Sendable {
    enum Kind: Sendable { case safari, chromium }

    let id: String
    let name: String
    let kind: Kind

    static let supported: [Browser] = [
        .init(id: "com.apple.Safari", name: "Safari", kind: .safari),
        .init(id: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview", kind: .safari),
        .init(id: "com.brave.Browser", name: "Brave", kind: .chromium),
        .init(id: "com.google.Chrome", name: "Chrome", kind: .chromium),
        .init(id: "com.microsoft.edgemac", name: "Edge", kind: .chromium),
        .init(id: "com.vivaldi.Vivaldi", name: "Vivaldi", kind: .chromium),
    ]

    /// Browsers that can't be asked. They close while any site is blocked.
    static let closed: Set<String> = [
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "app.zen-browser.zen",
        "org.torproject.torbrowser", "com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.duckduckgo.macos.browser",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.kagi.kagimacOS", "org.chromium.Chromium", "io.gitlab.librewolf-community.librewolf",
        "ai.perplexity.comet", "com.openai.atlas", "com.brave.Browser.beta", "com.brave.Browser.nightly", "com.google.Chrome.beta", "com.google.Chrome.canary",
    ]

    enum Permission: Sendable { case granted, denied, notAsked, notRunning }

    /// Asking shows the system's own question and waits for its answer.
    func permission(asking: Bool = false) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        defer { withExtendedLifetime(target) {} }
        guard let description = target.aeDesc else { return .notRunning }
        switch AEDeterminePermissionToAutomateTarget(description, typeWildCard, typeWildCard, asking) {
        case noErr: return .granted
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(procNotFound): return .notRunning
        default: return .denied
        }
    }

    /// Puts `page` over every tab showing one of the sites that isn't free.
    /// Returns the sites it covered.
    func cover(_ sites: Set<String>, except free: Set<String>, with page: String) throws -> [String] {
        func paused(_ address: String?) -> String? { Sites.paused(address ?? "", in: sites, except: free) }

        var covered: [String] = []
        for window in try list(property("ID  ", of: every("cwin"))) {
            let window = object("cwin", form: "ID  ", window, in: nil)
            // Some windows, like Safari's settings, have no tabs.
            guard let addresses = try? list(property(addressCode, of: every(tabCode, in: window))) else { continue }
            guard addresses.contains(where: { paused($0.stringValue) != nil }) else { continue }
            let ids = kind == .chromium ? try list(property("ID  ", of: every(tabCode, in: window))) : []

            for (index, address) in addresses.enumerated() where paused(address.stringValue) != nil {
                let tab: NSAppleEventDescriptor
                if kind == .chromium {
                    guard index < ids.count else { continue }
                    tab = object(tabCode, form: "ID  ", ids[index], in: window)
                } else {
                    tab = object(tabCode, form: "indx", NSAppleEventDescriptor(int32: Int32(index + 1)), in: window)
                }
                // Tabs may have moved since the list was read.
                guard let now = try? send("getd", property(addressCode, of: tab))?.stringValue, let site = paused(now) else { continue }
                _ = try send("setd", property(addressCode, of: tab), value: NSAppleEventDescriptor(string: page))
                covered.append(site)
            }
        }
        return covered
    }

    // MARK: - Apple events

    struct Failure: Error { let code: Int }

    private var tabCode: String { kind == .safari ? "bTab" : "CrTb" }
    private var addressCode: String { kind == .safari ? "pURL" : "URL " }

    private func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    private func object(_ type: String, form: String, _ data: NSAppleEventDescriptor, in container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(type)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(data, forKeyword: code("seld"))
        record.setDescriptor(container ?? .null(), forKeyword: code("from"))
        return record.coerce(toDescriptorType: typeObjectSpecifier) ?? record
    }

    private func every(_ type: String, in container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        var all = code("all ")
        let ordinal = NSAppleEventDescriptor(descriptorType: typeAbsoluteOrdinal, bytes: &all, length: 4) ?? .null()
        return object(type, form: "indx", ordinal, in: container)
    }

    private func property(_ name: String, of object: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        self.object("prop", form: "prop", NSAppleEventDescriptor(typeCode: code(name)), in: object)
    }

    private func list(_ object: NSAppleEventDescriptor) throws -> [NSAppleEventDescriptor] {
        guard let answer = try send("getd", object) else { return [] }
        guard answer.descriptorType == typeAEList else { return [answer] }
        return (0 ..< answer.numberOfItems).compactMap { answer.atIndex($0 + 1) }
    }

    private func send(_ event: String, _ object: NSAppleEventDescriptor, value: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor? {
        let message = NSAppleEventDescriptor(
            eventClass: code("core"), eventID: code(event), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: id),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        message.setParam(object, forKeyword: keyDirectObject)
        if let value { message.setParam(value, forKeyword: code("data")) }
        let reply = try message.sendEvent(options: [.waitForReply, .neverInteract], timeout: 4)
        if let error = reply.paramDescriptor(forKeyword: keyErrorNumber), error.int32Value != 0 { throw Failure(code: Int(error.int32Value)) }
        return reply.paramDescriptor(forKeyword: keyDirectObject)
    }
}

/// What a covered tab shows. It never says which site it was or why, since
/// somebody else may be looking at the screen.
nonisolated enum PausePage {
    static func address(until: Date?) -> String {
        let end = until.map { "Vuelve \(BlockText.when($0))." } ?? ""
        let html = """
        <!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>En pausa</title><style>
        :root{color-scheme:light dark;--fondo:#f5f5f7;--tinta:#1d1d1f;--suave:#6e6e73;--boton:#e3e3e8}
        @media(prefers-color-scheme:dark){:root{--fondo:#161617;--tinta:#f5f5f7;--suave:#a1a1a6;--boton:#2c2c2e}}
        body{margin:0;min-height:100vh;display:grid;place-content:center;justify-items:center;gap:12px;font:17px -apple-system,system-ui;background:var(--fondo);color:var(--tinta);text-align:center}
        h1{font-size:40px;font-weight:600;letter-spacing:-.02em;margin:0}p{margin:0;color:var(--suave)}
        button{font:inherit;font-size:15px;margin-top:16px;padding:10px 18px;border:0;border-radius:99px;background:var(--boton);color:inherit;cursor:pointer}
        </style><h1>En pausa</h1><p>\(end)</p><button onclick="history.back()">Volver a intentar</button></html>
        """
        return "data:text/html;charset=utf-8;base64," + Data(html.utf8).base64EncodedString()
    }
}
