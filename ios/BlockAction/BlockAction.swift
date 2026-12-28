import ManagedSettings
import UserNotifications

/// The buttons on a blocked app: close it, ask the other parent for time on
/// that one app, and later check the answer.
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
        let target = Target(application: application, domain: domain)
        if action == .secondaryButtonPressed {
            Task { await Self.checkOrAsk(for: target, reply: reply) }
            return
        }
        guard #available(iOS 26.4, *) else { return reply(.close) }
        switch action {
        case .firstSecondarySubmenuItemPressed: Task { await Self.ask(for: target, minutes: Unlocks.shieldChoices[0], reply: reply) }
        case .secondSecondarySubmenuItemPressed: Task { await Self.ask(for: target, minutes: Unlocks.shieldChoices[1], reply: reply) }
        case .thirdSecondarySubmenuItemPressed: Self.openTheApp(for: target, reply: reply)
        default: reply(.close)
        }
    }

    /// The shield only keeps what can be asked for.
    private static func draft(for target: Target) -> Unlocks.Draft? {
        let seen = ShieldMemory.lookup(application: target.application, domain: target.domain)
        guard let group = seen?.group ?? Blocking.load().group(for: target.application, domain: target.domain)?.name else { return nil }
        return Unlocks.Draft(groupName: group, name: seen?.name, application: target.application, domain: target.domain)
    }

    /// The button without a menu: looks for the answer to a request still
    /// waiting, or asks for the shortest time where the system has no menus.
    private static func checkOrAsk(for target: Target, reply: Reply) async {
        guard Unlocks.ask(for: target.application, domain: target.domain)?.isWaiting() == true else {
            return await ask(for: target, minutes: Unlocks.shieldChoices[0], reply: reply)
        }
        if await Unlocks.refresh() {
            Blocking.apply()
            Blocking.monitorUnlocks()
        }
        reply(.defer)
    }

    private static func ask(for target: Target, minutes: Int, reply: Reply) async {
        guard let draft = draft(for: target) else { return reply(.close) }
        do {
            _ = try await Unlocks.request(group: draft.groupName, name: draft.name, application: target.application, domain: target.domain, minutes: minutes)
        } catch {
            await tellToOpenTheApp()
        }
        reply(.defer)
    }

    private static func openTheApp(for target: Target, reply: Reply) {
        guard let draft = draft(for: target) else { return reply(.close) }
        Unlocks.leave(draft)
        if #available(iOS 26.5, *) { return reply(.openParentalControlsApp) }
        Task {
            await notify("Toca para elegir el tiempo", body: "Y escríbele un mensaje a \(Unlocks.partnerName).")
            reply(.defer)
        }
    }

    /// When the request can't leave from here, the app can still send it.
    private static func tellToOpenTheApp() async {
        await notify("No se envió la solicitud", body: "Abre Bloqueo en Alfonso para pedirle tiempo a \(Unlocks.partnerName).")
    }

    private static func notify(_ title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["url": "alfonsobries://bloqueo"]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "unlock-ask", content: content, trigger: nil))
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
