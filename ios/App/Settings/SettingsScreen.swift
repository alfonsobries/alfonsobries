import SwiftUI
import VisionKit

nonisolated struct AIModels: Codable, Equatable, Sendable {
    struct Model: Codable, Identifiable, Equatable, Sendable { let id: String; let label: String; let cost: String; let blurb: String; let recommended: Bool }
    struct Kind: Codable, Equatable, Sendable { let models: [Model]; let active: String }
    let chat: Kind
}

nonisolated struct TelegramLink: Codable, Equatable, Sendable { let linked: Bool; let username: String?; let url: URL? }

struct SettingsScreen: View {
    let api: API
    let person: Person
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(Session.self) private var session
    @Environment(Machine.self) private var machine
    @State private var models: AIModels?
    @State private var telegram: TelegramLink?
    @State private var isConfirmingSignOut = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Text(person.firstName.prefix(1)).font(.title2.weight(.semibold)).frame(width: 54, height: 54).background(Color(.tertiarySystemFill), in: .circle)
                        Text(person.firstName).font(.title3.weight(.semibold))
                    }
                }

                Section("Asistente") {
                    if person.member == .alfonso {
                        NavigationLink { ModelPicker(api: api, models: $models) } label: {
                            LabeledContent { Text(models?.chat.models.first { $0.id == models?.chat.active }?.label ?? "") } label: { Label("Modelo", systemImage: "cpu") }
                        }
                    }
                    Button { Task { await toggleTelegram() } } label: {
                        LabeledContent { Text(telegram.map { $0.linked ? ($0.username.map { "@\($0)" } ?? "Conectado") : "Conectar" } ?? "") } label: { Label("Telegram", systemImage: "paperplane") }.contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(telegram == nil)
                }

                Section("Privacidad") {
                    NavigationLink { LocationHistoryScreen() } label: {
                        LabeledContent { Text(LocationHistory.shared.isOn ? "Prendido" : "Apagado") } label: { Label("Historial de ubicación", systemImage: "location.circle") }
                    }
                }

                if person.member == .alfonso {
                    Section("Mi Mac") { NavigationLink { MachineSettings() } label: { LabeledContent { Text(machine.isPaired ? "Conectada" : "Sin conectar") } label: { Label(machine.pairing?.name ?? "Modelo local", systemImage: "desktopcomputer") } } }
                }

                Section { Button("Cerrar sesión", role: .destructive) { isConfirmingSignOut = true } } footer: {
                    Text("Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))").frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .navigationTitle("Ajustes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
            .confirmationDialog("¿Cerrar sesión?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) { Button("Cerrar sesión", role: .destructive) { dismiss(); session.signOut() } }
            .problem("No se pudo", $problem)
        }
        .task { await load() }
        .onChange(of: phase) { _, phase in if phase == .active { Task { await load() } } }
    }

    private func load() async {
        if person.member == .alfonso { models = (try? await api.get("ai-models")) ?? models }
        telegram = (try? await api.get("telegram")) ?? telegram
    }

    private func toggleTelegram() async {
        guard let telegram else { return }
        do {
            let fresh: TelegramLink = try await api.send(telegram.linked ? "DELETE" : "POST", "telegram")
            self.telegram = fresh
            if let url = fresh.url { openURL(url) }
        } catch { problem = error.localizedDescription }
    }
}

private struct ModelPicker: View {
    let api: API
    @Binding var models: AIModels?
    @State private var problem: String?

    var body: some View {
        List {
            if let models {
                ForEach(models.chat.models) { model in
                    Button { Task { await choose(model) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(model.label).font(.headline)
                                    Text(model.cost).font(.subheadline).foregroundStyle(.secondary)
                                    if model.recommended { Text("Recomendado").font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(.green.opacity(0.18), in: .capsule) }
                                }
                                Text(model.blurb).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.id == models.chat.active { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(model.id == models.chat.active ? .isSelected : [])
                }
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle("Modelo").navigationBarTitleDisplayMode(.inline).problem("No se pudo cambiar", $problem)
    }

    private func choose(_ model: AIModels.Model) async {
        do { models = try await api.send("PUT", "ai-models", ["kind": "chat", "id": .string(model.id)]) } catch { problem = error.localizedDescription }
    }
}

private struct MachineSettings: View {
    @Environment(Machine.self) private var machine
    @State private var isConnecting = false

    private var reach: String {
        switch machine.reach {
        case .unknown: "Buscando"
        case .unreachable: "No responde"
        case .rejected: "No conoce este iPhone"
        case .connected: "Conectada"
        }
    }

    var body: some View {
        @Bindable var machine = machine
        Form {
            Section {
                LabeledContent("Conexión", value: reach)
                Toggle(isOn: Binding { machine.model != .off } set: { on in Task { await machine.switchModel(on: on) } }) {
                    HStack { Text("Modelo local"); if machine.isSwitching { ProgressView().controlSize(.small) } }
                }
                .tint(.green).disabled(machine.reach != .connected || machine.isSwitching)
                NavigationLink { MachineModelList() } label: { LabeledContent("Modelo", value: machine.currentModel?.name ?? "") }
            } footer: { Text("Es lo mismo que correr `ai start` o `ai stop` en la Mac.\(machine.currentModel.map { " Prendido ocupa unos \($0.memory) GB de memoria." } ?? "")") }
            Section {
                Button { Task { isConnecting = true; await machine.pair(); await machine.refresh(); isConnecting = false } } label: {
                    HStack { Text("Volver a conectar"); Spacer(); if isConnecting { ProgressView() } }
                }
                .disabled(isConnecting)
            } footer: { Text("Este iPhone se conecta solo. Nada más necesita Tailscale activo aquí y en la Mac.") }
        }
        .navigationTitle("Mi Mac").navigationBarTitleDisplayMode(.inline)
        .refreshable { await machine.refresh() }
        .task { await machine.refresh() }
        .problem("Tu Mac", $machine.problem)
    }
}
