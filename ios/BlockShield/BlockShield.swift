import ManagedSettings
import ManagedSettingsUI
import UIKit

/// What a blocked app shows: until when, and where to unblock it.
final class BlockShield: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        shield(Blocking.load().group(for: application.token))
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        shield(Blocking.load().group(for: application.token, category: category.token))
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        shield(Blocking.load().group(for: nil, domain: webDomain.token))
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        shield(Blocking.load().group(for: nil, category: category.token, domain: webDomain.token))
    }

    private func shield(_ group: BlockGroup?) -> ShieldConfiguration {
        let reason = group.map { BlockText.reason($0.schedule, at: .now) } ?? "Bloqueada"
        let indigo = UIColor(red: 0.36, green: 0.30, blue: 0.93, alpha: 1)
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterial,
            icon: UIImage(systemName: "lock.fill")?.withTintColor(indigo, renderingMode: .alwaysOriginal),
            title: ShieldConfiguration.Label(text: "Bloqueada por ahora", color: .label),
            subtitle: ShieldConfiguration.Label(text: "\(reason).\nPara desbloquearla, abre Bloqueo en la app Alfonso.", color: .secondaryLabel),
            primaryButtonLabel: ShieldConfiguration.Label(text: "Entendido", color: .white),
            primaryButtonBackgroundColor: indigo
        )
    }
}
