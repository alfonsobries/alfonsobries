import ManagedSettings
import UserNotifications

/// The buttons on a blocked app: close it, or ask the other parent for time
/// on that one app and later check the answer.
final class BlockAction: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, application: application, domain: nil, reply: Reply(completionHandler))
    }

    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, application: nil, domain: webDomain, reply: Reply(completionHandler))
    }

    override func handle(action _: ShieldAction, for _: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(.close)
    }

    private func respond(to action: ShieldAction, application: ApplicationToken?, domain: WebDomainToken?, reply: Reply) {
        guard action == .secondaryButtonPressed else { return reply(.close) }
        let target = Target(application: application, domain: domain)
        Task { await Self.ask(for: target, reply: reply) }
    }

    /// Checks the answer to a request still waiting, or sends a new one.
    private static func ask(for target: Target, reply: Reply) async {
        let application = target.application
        let domain = target.domain
        if let ask = Unlocks.ask(for: application, domain: domain), ask.isWaiting() {
            if await Unlocks.refresh() {
                Blocking.apply()
                Blocking.monitorUnlocks()
            }
        } else {
            let seen = ShieldMemory.lookup(application: application, domain: domain)
            let group = seen?.group ?? Blocking.load().group(for: application, domain: domain)?.name ?? "Bloqueo"
            do {
                _ = try await Unlocks.request(group: group, name: seen?.name, application: application, domain: domain, minutes: Unlocks.shieldMinutes)
            } catch {
                await tellToOpenTheApp()
            }
        }
        reply(.defer)
    }

    /// When the request can't leave from here, the app can still send it.
    private static func tellToOpenTheApp() async {
        let content = UNMutableNotificationContent()
        content.title = "No se envió la solicitud"
        content.body = "Abre Bloqueo en Alfonso para pedirle tiempo a \(Unlocks.partnerName)."
        content.userInfo = ["url": "alfonsobries://bloqueo"]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "unlock-failed", content: content, trigger: nil))
    }
}

/// The blocked app or site, carried into the task that asks for it. Tokens are
/// plain values the system hands out, read but never changed here.
private struct Target: @unchecked Sendable {
    let application: ApplicationToken?
    let domain: WebDomainToken?
}

/// The system's completion handler, carried into the task that answers it.
private final class Reply: @unchecked Sendable {
    private let handler: (ShieldActionResponse) -> Void

    init(_ handler: @escaping (ShieldActionResponse) -> Void) { self.handler = handler }

    func callAsFunction(_ response: ShieldActionResponse) { handler(response) }
}
