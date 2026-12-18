import SwiftUI

/// The models the Mac can run: which one answers, and downloading or deleting
/// the rest. The same as `ai use`, `ai pull` and `ai rm`.
struct MachineModelList: View {
    @Environment(Machine.self) private var machine
    @State private var deleting: Machine.LocalModel?

    var body: some View {
        List {
            Section {
                ForEach(machine.models) { model in
                    MachineModelRow(model: model, delete: { deleting = model })
                }
            } footer: {
                Text("Solo uno está prendido a la vez. Los que no uses los puedes borrar para liberar espacio en la Mac y volver a bajarlos cuando quieras.")
            }
        }
        .overlay {
            if machine.models.isEmpty {
                if machine.reach == .connected {
                    ContentUnavailableView("Sin modelos", systemImage: "cpu", description: Text("Instala el comando ai en tu Mac."))
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Modelos").navigationBarTitleDisplayMode(.inline)
        .refreshable { await machine.refresh() }
        .task(id: machine.models.contains(where: \.downloading)) {
            await machine.refresh()
            while machine.models.contains(where: \.downloading), !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await machine.refresh()
            }
        }
        .confirmationDialog(deleting.map { "¿Borrar \($0.name)?" } ?? "", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { model in
            Button(model.downloading ? "Cancelar y borrar" : "Borrar de la Mac", role: .destructive) { Task { await machine.remove(model) } }
        } message: { model in
            Text("Libera \(Self.size(model.downloaded)). Lo puedes volver a bajar desde aquí.")
        }
        .sensoryFeedback(.success, trigger: machine.models.filter(\.installed).count) { old, new in new > old }
    }

    static func size(_ bytes: Int64) -> String {
        Measurement(value: Double(bytes) / 1e9, unit: UnitInformationStorage.gigabytes).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0 ... 1))))
    }
}

private struct MachineModelRow: View {
    let model: Machine.LocalModel
    let delete: () -> Void
    @Environment(Machine.self) private var machine

    private var isDefault: Bool { model.id == machine.defaultModel }
    private var isOn: Bool { model.id == machine.runningModel && machine.model == .on }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(model.name).font(.headline)
                        if isOn { Text("Prendido").font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).background(.green.opacity(0.18), in: .capsule) }
                    }
                    Text(model.detail).font(.subheadline).foregroundStyle(.secondary)
                    Text(facts).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 8)
                trailing
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(machine.isSwitching || machine.reach != .connected)
        .swipeActions {
            if model.installed || model.downloading {
                Button("Borrar", systemImage: "trash", role: .destructive, action: delete).disabled(isOn)
            }
        }
        .contextMenu {
            if model.installed || model.downloading {
                Button(model.downloading ? "Cancelar descarga" : "Borrar de la Mac", systemImage: "trash", role: .destructive, action: delete).disabled(isOn)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isDefault ? .isSelected : [])
        .accessibilityHint(model.installed ? "Úsalo en tu Mac" : model.downloading ? "" : "Bájalo a tu Mac")
    }

    private var facts: String {
        let size = MachineModelList.size(model.size)
        let sight = model.vision == false ? " · no ve fotos" : ""
        if model.downloading { return "Bajando \(MachineModelList.size(model.downloaded)) de \(size)" }
        if !model.installed { return "\(size) por bajar · usa \(model.memory) GB de memoria\(sight)" }
        return "\(size) · usa \(model.memory) GB de memoria\(sight)"
    }

    @ViewBuilder private var trailing: some View {
        if model.downloading {
            Gauge(value: model.progress) {
                Text("Bajando")
            } currentValueLabel: {
                Text(model.progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(.accentColor)
            .scaleEffect(0.8)
            .frame(width: 48, height: 48)
        } else if !model.installed {
            Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(.tint)
        } else if isDefault {
            if machine.isSwitching { ProgressView() } else { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
        }
    }

    private func choose() {
        if model.installed {
            Task { await machine.use(model) }
        } else if !model.downloading {
            Task { await machine.download(model) }
        }
    }
}

/// Where a new chat works: the Mac's own folders first, then its projects.
struct MachineFolderPicker: View {
    @Environment(Machine.self) private var machine
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        @Bindable var machine = machine
        let groups = Dictionary(grouping: machine.projects) { $0.kind ?? .project }

        Menu {
            Button("Carpeta nueva", systemImage: "folder.badge.plus") { name = ""; isNaming = true }
            Divider()
            Picker("Carpeta", selection: $machine.project) {
                Section("Tus carpetas") { ForEach(groups[.workspace] ?? []) { Label($0.name, systemImage: "folder").tag(Optional($0)) } }
                Section("Proyectos") { ForEach(groups[.project] ?? []) { Label($0.name, systemImage: "chevron.left.forwardslash.chevron.right").tag(Optional($0)) } }
                Section { ForEach(groups[.home] ?? []) { Label($0.name, systemImage: "house").tag(Optional($0)) } }
            }
        } label: {
            HStack(spacing: 4) {
                Text(machine.project?.name ?? "Elegir").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Carpeta: \(machine.project?.name ?? "ninguna")")
        .alert("Carpeta nueva", isPresented: $isNaming) {
            TextField("Nombre", text: $name)
            Button("Cancelar", role: .cancel) {}
            Button("Crear") { Task { await machine.makeFolder(named: name.trimmingCharacters(in: .whitespaces)) } }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: {
            Text("Se crea en la carpeta ai de tu Mac y los chats nuevos trabajan ahí.")
        }
    }
}
