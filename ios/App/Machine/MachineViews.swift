import SwiftUI

/// A new chat with the Mac: what state it is in and where it will work.
struct MachineWelcome: View {
    @Environment(Machine.self) private var machine

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(systemName: "desktopcomputer").font(.system(size: 44, weight: .light)).foregroundStyle(machine.model == .on && machine.reach == .connected ? Color.primary : .secondary)
                Text(headline).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }

            switch machine.reach {
            case .unknown: ProgressView()
            case .unreachable: Button("Buscar otra vez") { Task { await machine.refresh() } }.buttonStyle(.bordered).buttonBorderShape(.capsule)
            case .rejected: EmptyView()
            case .connected:
                if machine.model != .on {
                    Button { Task { await machine.switchModel(on: true) } } label: {
                        HStack { if machine.isSwitching { ProgressView().tint(Color(.systemBackground)) }; Text(machine.isSwitching ? "Prendiendo" : "Prender \(machine.currentModel?.name ?? "modelo")") }
                            .font(.headline).foregroundStyle(Color(.systemBackground)).frame(minWidth: 170, minHeight: 34)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(machine.isSwitching)
                }
                options
            }
        }
        .padding(24)
        .task { await machine.refresh() }
    }

    private var options: some View {
        @Bindable var machine = machine

        return VStack(spacing: 0) {
            NavigationLink { MachineModelList() } label: {
                HStack {
                    Label("Modelo", systemImage: "cpu").foregroundStyle(.primary)
                    Spacer()
                    Text(machine.currentModel?.name ?? "Elegir").foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Divider()
            HStack {
                Label("Carpeta", systemImage: "folder")
                Spacer()
                MachineFolderPicker()
            }
            .frame(minHeight: 52)
            Divider()
            Toggle(isOn: $machine.isAutomatic) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Automático", systemImage: "bolt")
                    Text(machine.isAutomatic ? "Prendido: corre comandos y edita sin preguntarte." : "Apagado: te pregunta antes de correr o editar algo.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .tint(.orange)
            .padding(.vertical, 12)
        }
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
        .frame(maxWidth: 360)
    }

    private var headline: String {
        switch machine.reach {
        case .unknown: "Buscando tu Mac"
        case .unreachable: "Tu Mac no responde"
        case .rejected: "Tu Mac no conoce este iPhone"
        case .connected: machine.model == .on ? "Tu Mac está lista" : machine.isSwitching ? "Cargando el modelo" : "El modelo está apagado"
        }
    }

    private var detail: String {
        switch machine.reach {
        case .unknown: "Un momento."
        case .unreachable: "Revisa que esté despierta y que Tailscale esté activo en los dos."
        case .rejected: "En ella corre companion/install.sh phones."
        case .connected: machine.model == .on ? "Todo lo que platiques aquí se queda en ella." : "Se prende solo al mandar un mensaje.\(machine.currentModel.map { " Ocupa unos \($0.memory) GB de memoria." } ?? "")"
        }
    }
}

/// What the Mac is waiting for permission to do.
struct PermissionStack: View {
    let thread: MachineThread

    var body: some View {
        if let request = thread.permissions.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(title(request), systemImage: "hand.raised.fill").font(.subheadline.weight(.semibold))
                    Spacer()
                    if thread.permissions.count > 1 { Text("1 de \(thread.permissions.count)").font(.caption).foregroundStyle(.secondary) }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.resources.joined(separator: "\n")).textSelection(.enabled).padding(.bottom, request.changes.isEmpty ? 0 : 4)
                        ForEach(Array(request.changes.enumerated()), id: \.offset) { _, line in
                            Text(line).foregroundStyle(line.hasPrefix("+") ? .green : .red)
                        }
                    }
                    .font(.footnote.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicatorsFlash(onAppear: true)
                .frame(maxHeight: 140)
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button { thread.answer(request, .reject) } label: { Text("No").frame(maxWidth: .infinity, minHeight: 28) }.buttonStyle(.bordered)
                    Button { thread.answer(request, .always) } label: { Text("Siempre").frame(maxWidth: .infinity, minHeight: 28) }.buttonStyle(.bordered)
                    Button { thread.answer(request, .once) } label: {
                        Text("Permitir").fontWeight(.semibold).foregroundStyle(Color(.systemBackground)).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .buttonBorderShape(.capsule)
            }
            .padding(16)
            .glassEffect(in: .rect(cornerRadius: 26))
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .sensoryFeedback(.warning, trigger: request.id)
            .id(request.id)
        }
    }

    private func title(_ request: MachinePermission) -> String {
        switch request.action {
        case "shell", "bash": "Quiere correr un comando"
        case "edit", "write", "patch": "Quiere editar un archivo"
        case "read": "Quiere leer un archivo"
        case "external_directory": "Quiere entrar a otra carpeta"
        case "webfetch", "websearch": "Quiere entrar a internet"
        default: "Quiere usar \(request.action)"
        }
    }
}
