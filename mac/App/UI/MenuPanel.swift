import ServiceManagement
import SwiftUI

/// What opens from the menu bar. The first page has what is used every day;
/// each area opens its own page in the same place.
struct MenuPanel: View {
    enum Page: Hashable { case home, unit(String), plugs, plug(String), vpn, countries, translations, blocking, gym, plants }

    @Bindable var blocking: BlockGuard
    let session: Session
    @State private var page = Page.home
    @Environment(\.appearsActive) private var isOpen

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .home: homePage
            case let .unit(id): if let home = session.home { UnitPage(store: home.climate, id: id, back: goHome) }
            case .plugs: if let home = session.home { PlugsPage(store: home.plugs, openPlug: { page = .plug($0) }, back: goHome) }
            case let .plug(id): if let home = session.home { PlugPage(store: home.plugs, id: id) { page = .plugs } }
            case .vpn: if let home = session.home { VPNPage(store: home.vpn, page: $page) }
            case .countries: if let home = session.home { CountriesPage(store: home.vpn) { page = .vpn } }
            case .translations: if let home = session.home { TranslationsPage(store: home.translator, back: goHome) }
            case .plants: if let home = session.home { PlantsPage(plants: .shared, store: home.plants, back: goHome) }
            case .gym: if let home = session.home { GymPage(gym: .shared, store: home.gym, back: goHome) }
            case .blocking: BlockingPage(blocking: blocking, back: goHome)
            }
        }
        .padding(14)
        .frame(width: 360)
        .task(id: isOpen) { if isOpen { await keepFresh() } }
        .onChange(of: session.home == nil) { page = .home }
    }

    @ViewBuilder private var homePage: some View {
        if let home = session.home {
            TranslatorCard(store: home.translator) { page = .translations }
            MacCard(space: .shared, memory: .shared)
            ClimateCard(store: home.climate) { page = .unit($0) }
            // What needs somebody today comes out of the row below.
            if isPlantsDay(home) { PlantsCard(plants: .shared, store: home.plants) { page = .plants } }
        } else {
            LinkCard(link: session.link)
            MacCard(space: .shared, memory: .shared)
        }
        BlockingCard(blocking: blocking) { page = .blocking }
        if let home = session.home { more(home) }
        PanelFooter(blocking: blocking, session: session)
    }

    private func isPlantsDay(_ home: Session.Home) -> Bool { !home.plants.due(at: PlantGuard.shared.now).isEmpty }

    /// Used now and then: only their icon, lit when something is on.
    private func more(_ home: Session.Home) -> some View {
        HStack(spacing: 6) {
            MoreButton(icon: "powerplug.fill", title: "Conectores", tint: home.plugs.onCount > 0 ? .orange : nil, count: home.plugs.onCount) { page = .plugs }
            MoreButton(icon: "lock.shield.fill", title: "VPN", tint: home.vpn.status?.on == true ? .teal : nil) { page = .vpn }
            MoreButton(icon: "figure.strengthtraining.traditional", title: "Gimnasio", tint: home.gym.stats.streak > 0 ? .green : nil, count: home.gym.stats.streak) { page = .gym }
            MoreButton(icon: "leaf.fill", title: "Plantas", tint: isPlantsDay(home) ? .blue : nil) { page = .plants }
        }
    }

    private func goHome() { page = .home }

    /// Only while it is open: somebody can use the wall remote or the phone.
    private func keepFresh() async {
        guard let home = session.home else { return }
        async let translations: Void = home.translator.refresh()
        async let gym: Void = home.gym.refresh()
        async let plants: Void = home.plants.refresh()
        async let climate: Void = repeating({ .seconds(20) }) { await home.climate.refresh() }
        async let plugs: Void = repeating({ .seconds(10) }) { await home.plugs.refresh() }
        async let vpn: Void = repeating({ .seconds(home.vpn.isChanging ? 3 : 20) }) { await home.vpn.refresh(brief: page != .vpn) }
        _ = await (translations, gym, plants, climate, plugs, vpn)
    }

    private func repeating(_ pause: @MainActor () -> Duration, _ work: @MainActor () async -> Void) async {
        while !Task.isCancelled {
            await work()
            try? await Task.sleep(for: pause())
        }
    }
}

// MARK: - Pieces

extension View {
    func panelCard() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Button("Atrás", systemImage: "chevron.left", action: back).labelStyle(.iconOnly).buttonStyle(.borderless).font(.headline)
                .keyboardShortcut(.cancelAction)
            Text(title).font(.headline).lineLimit(1)
            Spacer()
            trailing
        }
        .frame(minHeight: 28)
    }
}

/// A row that opens a page, with its own controls at the end.
struct PanelRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let open: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(tint == .secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                        .frame(width: 30, height: 30)
                        .background(tint == .secondary ? AnyShapeStyle(.quaternary) : AnyShapeStyle(tint), in: .circle)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).lineLimit(1)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Abre los detalles")
            trailing
        }
        .frame(minHeight: 36)
    }
}

private struct MoreButton: View {
    let icon: String
    let title: String
    let tint: Color?
    var count = 0
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(tint == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                    .frame(width: 30, height: 30).background(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.quaternary), in: .circle)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 { Text("\(count)").font(.caption2.weight(.bold)).monospacedDigit().padding(.horizontal, 4).background(.background, in: .capsule).offset(x: 6, y: -4) }
                    }
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityValue(tint == nil ? "" : count > 0 ? "\(count)" : "Activo")
    }
}

private struct PanelFooter: View {
    let blocking: BlockGuard
    let session: Session
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack {
            Text(session.person?.firstName ?? "Alfonso").font(.subheadline)
            Spacer()
            Menu {
                if GuardInstaller.shared.state == .missing { Toggle("Abrir al iniciar sesión", isOn: Binding { opensAtLogin } set: { setLogin($0) }) }
                if session.person != nil { Button("Cerrar sesión") { session.signOut() } }
                if GuardInstaller.shared.state == .missing {
                    Divider()
                    Button("Salir") { NSApp.terminate(nil) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Más opciones")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private func setLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, !opensAtLogin { SMAppService.openSystemSettingsLoginItems() }
    }
}
