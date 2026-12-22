import SwiftUI

struct BlockingCard: View {
    let blocking: BlockGuard
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelRow(icon: isPaused ? "lock.fill" : "lock.open.fill", tint: isPaused ? .indigo : .secondary, title: "Bloqueo", detail: detail, open: open) {}
            UnseenBrowsers(blocking: blocking)
            AskRows(blocking: blocking)
        }
        .panelCard()
    }

    private var isPaused: Bool { !blocking.blockedGroups.isEmpty }

    private var detail: String {
        if blocking.plan.groups.isEmpty { return "Aún no hay grupos" }
        return isPaused ? blocking.blockedGroups.map(\.name).formatted(.list(type: .and).locale(Format.locale)) : "Nada en pausa"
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

/// The requests in course and the way to make one, for what was just paused.
private struct AskRows: View {
    @Bindable var blocking: BlockGuard

    var body: some View {
        let asks = blocking.asks
        ForEach(asks.live(at: blocking.now)) { ask in
            Label(text(ask), systemImage: ask.status == .pending ? "hourglass" : "lock.open").font(.subheadline).foregroundStyle(.secondary)
        }
        if asks.canAsk, let about = blocking.lastPaused, !blocking.blockedGroups.isEmpty, !asks.live(at: blocking.now).contains(where: { $0.about == about }) {
            HStack {
                Text(about.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Menu("Pedirle a \(asks.partner)") {
                    ForEach([15, 30, 60, 120], id: \.self) { minutes in
                        Button(BlockText.duration(minutes)) { Task { await asks.ask(for: about, minutes: minutes) } }
                    }
                }
                .fixedSize().disabled(asks.isSending)
            }
        }
        if let problem = asks.problem { ProblemNote(text: problem) { asks.problem = nil } }
    }

    private func text(_ ask: Asks.Ask) -> String {
        if let until = ask.until { return "\(ask.about.name), libre hasta \(BlockText.when(until, now: blocking.now))" }
        return "Esperando a \(blocking.asks.partner): \(ask.about.name), \(BlockText.duration(ask.minutes))"
    }
}

struct BlockingPage: View {
    @Bindable var blocking: BlockGuard
    let back: () -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PageHeader(title: "Bloqueo", back: back) {}
        UnseenBrowsers(blocking: blocking)
        AskRows(blocking: blocking)
        VStack(spacing: 8) {
            if blocking.plan.groups.isEmpty { Text("Aún no hay nada que bloquear.").foregroundStyle(.secondary) }
            ForEach(blocking.plan.groups) { group in
                let isBlocked = blocking.blockedGroups.contains { $0.id == group.id }
                HStack(spacing: 10) {
                    Circle().fill(isBlocked ? AnyShapeStyle(.indigo) : AnyShapeStyle(.quaternary)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(group.name).lineLimit(1)
                        Text(BlockText.reason(group.schedule, at: blocking.now)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(isBlocked ? "Bloqueado" : "Abierto")
            }
        }
        .panelCard()
        if Session.shared.person?.member == .alfonso { AdultRow(blocking: blocking).panelCard() }
        GuardRow(installer: .shared).panelCard()
        Button("Grupos y horarios…") {
            openWindow(id: "bloqueo")
            NSApp.activate()
        }
    }
}

/// The service that keeps the app open.
private struct GuardRow: View {
    @Bindable var installer: GuardInstaller

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(installer.state == .ready ? "Esta Mac está protegida" : "Proteger esta Mac")
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if installer.isWorking { ProgressView().controlSize(.small) } else if installer.state == .ready { Image(systemName: "checkmark.shield.fill").foregroundStyle(.green).accessibilityHidden(true) } else {
                    Button(installer.state == .old ? "Actualizar" : "Proteger") { Task { await installer.install() } }
                }
            }
            if let problem = installer.problem { ProblemNote(text: problem) { installer.problem = nil } }
        }
        .onAppear { installer.check() }
    }

    private var detail: String {
        switch installer.state {
        case .ready: "La app se vuelve a abrir si se cierra"
        case .old: "Hay una versión nueva. Pide la contraseña de tu Mac"
        case .missing: "La app se vuelve a abrir si se cierra. Pide la contraseña de tu Mac una vez"
        }
    }
}

private struct AdultRow: View {
    let blocking: BlockGuard
    @State private var isConfirming = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Sitios para adultos")
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if blocking.plan.blocksAdult { Image(systemName: "lock.fill").foregroundStyle(.indigo).accessibilityLabel("Prendido") } else if isConfirming {
                Button("No") { isConfirming = false }
                Button("Sí, para siempre") { blocking.change { $0.blocksAdult = true } }.buttonStyle(.borderedProminent)
            } else { Button("Bloquear") { isConfirming = true } }
        }
    }

    private var detail: String {
        let list = blocking.adult
        guard blocking.plan.blocksAdult else { return isConfirming ? "Después no se puede apagar" : "La lista se actualiza sola" }
        guard let date = list.updatedAt else { return list.hasFailed ? "No se pudo bajar la lista. Se intenta otra vez." : "Bajando la lista…" }
        return "\(list.sites.count.formatted(.number.locale(Format.locale))) sitios, lista del \(date.formatted(.dateTime.day().month(.wide).locale(Format.locale)))"
    }
}
