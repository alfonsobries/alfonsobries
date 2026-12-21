import ServiceManagement
import SwiftUI

/// What opens from the menu bar: what is on pause now, and until when.
struct MenuPanel: View {
    @Bindable var blocking: BlockGuard
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !blocking.unseen.isEmpty { permissions }
            if blocking.plan.groups.isEmpty { empty } else { groups }
            footer
        }
        .padding(16)
        .frame(width: 340)
        .animation(.snappy, value: blocking.plan)
        .animation(.snappy, value: blocking.unseen)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: isPaused ? "lock.fill" : "lock.open.fill")
                .font(.title3).foregroundStyle(isPaused ? .white : .secondary)
                .frame(width: 40, height: 40)
                .background(isPaused ? AnyShapeStyle(.indigo) : AnyShapeStyle(.quaternary), in: .circle)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text("Modo pruebas").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if !blocking.plan.groups.isEmpty {
                Button(blocking.plan.isEverythingFree ? "Volver a bloquear" : "Desbloquear todo") {
                    blocking.change { $0.isEverythingFree.toggle() }
                }
                .controlSize(.regular)
            }
        }
    }

    private var isPaused: Bool { !blocking.blockedGroups.isEmpty }

    private var title: String {
        if blocking.plan.isEverythingFree { return "Todo abierto" }
        return isPaused ? "Bloqueo activo" : "Nada en pausa"
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocking.unseen, id: \.self) { browser in
                HStack {
                    Label("\(browser.name) no está cubierto", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("Permitir") { blocking.allow(browser) }
                }
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 12))
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text("Aún no hay nada que bloquear").foregroundStyle(.secondary)
            Button("Crear un grupo") { open() }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
    }

    private var groups: some View {
        VStack(spacing: 0) {
            ForEach(blocking.plan.groups) { group in
                let isBlocked = blocking.blockedGroups.contains { $0.id == group.id }
                HStack(spacing: 10) {
                    Circle().fill(isBlocked ? AnyShapeStyle(.indigo) : AnyShapeStyle(.quaternary)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.name).lineLimit(1)
                        Text(blocking.plan.isEverythingFree ? "Abierto" : BlockText.reason(group.schedule, at: blocking.now))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityValue(isBlocked ? "Bloqueado" : "Abierto")
                if group.id != blocking.plan.groups.last?.id { Divider().padding(.leading, 30) }
            }
        }
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Button("Grupos y horarios…") { open() }.buttonStyle(.plain)
            Spacer()
            Menu {
                Toggle("Abrir al iniciar sesión", isOn: Binding { opensAtLogin } set: { setLogin($0) })
                Divider()
                Button("Salir") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Más opciones")
        }
        .foregroundStyle(.secondary)
    }

    private func open() {
        openWindow(id: "bloqueo")
        NSApp.activate()
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            blocking.problem = "No se pudo cambiar. Revísalo en Ajustes, en Ítems de inicio."
            open()
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
