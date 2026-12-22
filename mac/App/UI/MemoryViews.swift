import SwiftUI

/// What is open, in the order it helps: what is left over, what needs a look,
/// and what is being used.
struct MemoryPage: View {
    let store: MemoryStore
    @State private var isConfirming = false
    @State private var showsUsed = false

    var body: some View {
        List {
            Section { MemoryBar(status: store.status) }
            if store.lookedAt == nil {
                HStack { Spacer(); ProgressView("Viendo qué está abierto…"); Spacer() }.padding(.vertical, 40)
            } else {
                section("Sobra", "Nadie lo usa. Si hace falta, se vuelve a prender.", store.ready)
                section("Por revisar", "Puede que alguien lo use: mira por qué.", store.items.filter { $0.canChoose && !$0.isReady })
                let used = store.items.filter { !$0.canChoose }
                Section(isExpanded: $showsUsed) { ForEach(used) { MemoryRow(store: store, item: $0) } } header: { header("En uso", nil, used) }
            }
        }
        .listStyle(.sidebar).scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { if !store.marked.isEmpty || store.closing != nil { basket } }
        .navigationTitle("Memoria")
        .task { await store.look() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if store.isLooking { ProgressView().controlSize(.small).accessibilityLabel("Actualizando") } else {
                    Button("Actualizar", systemImage: "arrow.clockwise") { Task { await store.look() } }.help("Actualizar").disabled(store.closing != nil)
                }
            }
        }
        .confirmationDialog(store.chosen.count == 1 ? "¿Cerrar \(store.chosen.first?.title ?? "")?" : "¿Cerrar \(store.chosen.count) cosas?", isPresented: $isConfirming) {
            Button("Cerrar", role: .destructive) { Task { await store.close() } }
        } message: {
            Text("Usan \(SpaceText.bytes(store.chosen.memory)). Lo que no esté guardado en ellas se pierde; las apps preguntan antes.")
        }
        .alert("No se pudo con todo", isPresented: Binding { !store.problems.isEmpty } set: { if !$0 { store.problems = [] } }) {
            Button("Entendido", role: .cancel) {}
        } message: { Text(store.problems.joined(separator: "\n")) }
    }

    @ViewBuilder private func section(_ title: String, _ detail: String, _ items: [MemoryItem]) -> some View {
        if !items.isEmpty { Section { ForEach(items) { MemoryRow(store: store, item: $0) } } header: { header(title, detail, items) } }
    }

    private func header(_ title: String, _ detail: String?, _ items: [MemoryItem]) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).foregroundStyle(.primary)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(SpaceText.bytes(items.memory)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            if title == "Sobra" {
                let isOn = items.allSatisfy { store.marked.contains($0.id) }
                Button(isOn ? "Desmarcar" : "Elegir todo") { store.mark(items, !isOn) }.controlSize(.small)
            }
        }
        .padding(.vertical, 6)
    }

    private var basket: some View {
        HStack(spacing: 12) {
            if let closing = store.closing {
                ProgressView().controlSize(.small)
                Text("Cerrando \(closing)").lineLimit(1)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(store.chosen.count == 1 ? "1 elegida" : "\(store.chosen.count) elegidas").font(.headline)
                    Text("Usan \(SpaceText.bytes(store.chosen.memory))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button("Desmarcar todo") { store.clearChoice() }
                Button("Cerrar…") { isConfirming = true }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(.bar).overlay(alignment: .top) { Divider() }
    }
}

private struct MemoryBar: View {
    let status: MemoryStatus

    var body: some View {
        let part = Double(status.used) / Double(max(1, status.total))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(status.title).font(.title2.weight(.semibold)).foregroundStyle(status.isLow ? .orange : .primary)
                Spacer()
                Text("\(SpaceText.bytes(status.used)) de \(SpaceText.bytes(status.total))").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, part)).tint(status.isLow ? .orange : .blue).accessibilityLabel("Memoria en uso")
            if status.swap > 1_000_000_000 {
                Text("Otros \(SpaceText.bytes(status.swap)) no cupieron y están en el disco: por eso se siente lenta.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

private struct MemoryRow: View {
    let store: MemoryStore
    let item: MemoryItem

    var body: some View {
        HStack(spacing: 10) {
            if item.canChoose {
                Toggle(item.title, isOn: Binding { store.marked.contains(item.id) } set: { store.mark([item], $0) }).labelsHidden().toggleStyle(.checkbox)
            } else {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).frame(width: 16).accessibilityLabel("En uso")
            }
            if item.kind == .apps { Image(nsImage: NSWorkspace.shared.icon(forFile: String(item.id.dropFirst(4)))).resizable().frame(width: 26, height: 26).accessibilityHidden(true) }
            else { Image(systemName: item.kind.icon).foregroundStyle(.secondary).frame(width: 26).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text([item.kind == .apps ? nil : item.kind.title, item.detail.isEmpty ? nil : item.detail, item.note ?? "Nadie lo usa"].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(item.isReady ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(SpaceText.bytes(item.memory)).monospacedDigit()
        }
        .padding(.vertical, 3)
        .help([item.command, item.folder.map(SpaceText.path), "Desde \(MemoryScan.ago(item.since, .now)), \(item.members.count) procesos"].compactMap(\.self).joined(separator: "\n"))
        .contextMenu {
            if let folder = item.folder { Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: folder)]) } }
            Button("Copiar comando") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.command, forType: .string)
            }
        }
    }
}
