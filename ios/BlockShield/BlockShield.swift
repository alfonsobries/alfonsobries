import ManagedSettings
import ManagedSettingsUI
import UIKit

/// What a blocked app shows: until when, and a button to ask the other
/// parent for time on that one app, with how much to ask for.
final class BlockShield: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        shield(application: application.token, domain: nil, name: application.localizedDisplayName, group: Blocking.load().group(for: application.token))
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        shield(application: application.token, domain: nil, name: application.localizedDisplayName, group: Blocking.load().group(for: application.token, category: category.token))
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        shield(application: nil, domain: webDomain.token, name: webDomain.domain, group: Blocking.load().group(for: nil, domain: webDomain.token))
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        shield(application: nil, domain: webDomain.token, name: webDomain.domain, group: Blocking.load().group(for: nil, category: category.token, domain: webDomain.token))
    }

    private func shield(application: ApplicationToken?, domain: WebDomainToken?, name: String?, group: BlockGroup?) -> ShieldConfiguration {
        // An app can be on pause for the gym and nothing else, or for both.
        if GymBlock.load().isCovering(at: .now) {
            return ShieldConfiguration(
                backgroundBlurStyle: .systemThickMaterial,
                icon: UIImage(systemName: "figure.strengthtraining.traditional")?.withTintColor(.systemGreen, renderingMode: .alwaysOriginal),
                title: ShieldConfiguration.Label(text: "En pausa", color: .label),
                subtitle: ShieldConfiguration.Label(text: "Se abre cuando respondas en Gimnasio.", color: .secondaryLabel),
                primaryButtonLabel: ShieldConfiguration.Label(text: "Entendido", color: .white),
                primaryButtonBackgroundColor: .systemGreen
            )
        }
        // Nothing to ask for, and nothing kept of what it was.
        let rule = AskRule.decide(application: application, domain: domain, group: group, plan: Blocking.load(), asks: Unlocks.load(), at: .now)
        guard let group, rule != .refused else {
            ShieldMemory.forget(application: application, domain: domain)
            return ShieldConfiguration(
                backgroundBlurStyle: .systemThickMaterial,
                icon: UIImage(systemName: "lock.fill")?.withTintColor(.systemGray, renderingMode: .alwaysOriginal),
                title: ShieldConfiguration.Label(text: "No disponible", color: .label),
                primaryButtonLabel: ShieldConfiguration.Label(text: "Entendido", color: .white),
                primaryButtonBackgroundColor: .systemGray
            )
        }
        let name = rule == .named ? name : "un sitio de \(group.name)"
        ShieldMemory.remember(.init(application: application, domain: domain, name: name, group: group.name))
        let partner = Unlocks.partnerName
        let reason = BlockText.reason(group.schedule, at: .now)
        let ask = Unlocks.ask(for: application, domain: domain)
        let indigo = UIColor(red: 0.36, green: 0.30, blue: 0.93, alpha: 1)

        let title: String
        let subtitle: String
        let button: String
        var canChoose = true
        if let ask, ask.isWaiting() {
            title = "Esperando a \(partner)"
            subtitle = "Le pediste tiempo para \(name ?? ask.name). Te aviso cuando responda."
            button = "Revisar respuesta"
            canChoose = false
        } else if let ask, ask.status == .denied, Date.now.timeIntervalSince(ask.askedAt) < 60 * 60 {
            title = "Bloqueada por ahora"
            subtitle = "\(partner) dijo que no. \(reason)."
            button = "Pedir otra vez"
        } else {
            title = "Bloqueada por ahora"
            subtitle = "\(reason)."
            button = "Pedirle tiempo a \(partner)"
        }

        let icon = UIImage(systemName: "lock.fill")?.withTintColor(indigo, renderingMode: .alwaysOriginal)
        guard #available(iOS 26.4, *) else {
            return ShieldConfiguration(
                backgroundBlurStyle: .systemThickMaterial,
                icon: icon,
                title: ShieldConfiguration.Label(text: title, color: .label),
                subtitle: ShieldConfiguration.Label(text: subtitle, color: .secondaryLabel),
                primaryButtonLabel: ShieldConfiguration.Label(text: "Entendido", color: .white),
                primaryButtonBackgroundColor: indigo,
                secondaryButtonLabel: ShieldConfiguration.Label(text: button, color: indigo)
            )
        }
        let choices = Unlocks.shieldChoices.map(BlockText.duration) + ["Otro tiempo o mensaje"]
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterial,
            icon: icon,
            title: ShieldConfiguration.Label(text: title, color: .label),
            subtitle: ShieldConfiguration.Label(text: subtitle, color: .secondaryLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: "Entendido", color: .white),
            primaryButtonBackgroundColor: indigo,
            secondaryButtonLabel: ShieldConfiguration.Label(text: button, color: indigo),
            secondaryButtonSubmenuItems: canChoose ? choices : nil
        )
    }
}
