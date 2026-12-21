import SwiftUI

struct BlockingCard: View {
    let blocking: BlockGuard
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelRow(icon: isPaused ? "lock.fill" : "lock.open.fill", tint: isPaused ? .indigo : .secondary, title: "Bloqueo", detail: detail, open: open) {
                FreeButton(blocking: blocking)
            }
            UnseenBrowsers(blocking: blocking)
        }
        .panelCard()
    }

    private var isPaused: Bool { !blocking.blockedGroups.isEmpty }

    private var detail: String {
        if blocking.plan.isEverythingFree { return "Todo abierto" }
        if blocking.plan.groups.isEmpty { return "Aún no hay grupos" }
        return isPaused ? blocking.blockedGroups.map(\.name).formatted(.list(type: .and).locale(Format.locale)) : "Nada en pausa"
    }
}

/// Only while testing: everything opens with one click.
private struct FreeButton: View {
    let blocking: BlockGuard

    var body: some View {
        if !blocking.plan.groups.isEmpty {
            Button(blocking.plan.isEverythingFree ? "Bloquear" : "Desbloquear") { blocking.change { $0.isEverythingFree.toggle() } }
        }
    }
}

private struct UnseenBrowsers: View {
    let blocking: BlockGuard

    var body: some View {
        ForEach(blocking.unseen, id: \.self) { browser in
            HStack {
                Label("\(browser.name) no está cubierto", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Button("Permitir") { blocking.allow(browser) }
            }
        }
    }
}

struct BlockingPage: View {
    @Bindable var blocking: BlockGuard
    let back: () -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PageHeader(title: "Bloqueo", back: back) { FreeButton(blocking: blocking) }
        UnseenBrowsers(blocking: blocking)
        VStack(spacing: 8) {
            if blocking.plan.groups.isEmpty { Text("Aún no hay nada que bloquear.").foregroundStyle(.secondary) }
            ForEach(blocking.plan.groups) { group in
                let isBlocked = blocking.blockedGroups.contains { $0.id == group.id }
                HStack(spacing: 10) {
                    Circle().fill(isBlocked ? AnyShapeStyle(.indigo) : AnyShapeStyle(.quaternary)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(group.name).lineLimit(1)
                        Text(blocking.plan.isEverythingFree ? "Abierto" : BlockText.reason(group.schedule, at: blocking.now)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(isBlocked ? "Bloqueado" : "Abierto")
            }
        }
        .panelCard()
        Button("Grupos y horarios…") {
            openWindow(id: "bloqueo")
            NSApp.activate()
        }
    }
}
