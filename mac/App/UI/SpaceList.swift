import SwiftUI

/// One section of what was found, in groups, to mark with the mouse or with the
/// arrows and the space bar.
struct SpaceList: View {
    enum Order: String, CaseIterable { case size = "Más pesado", age = "Más viejo" }

    let store: SpaceStore
    let section: SpaceKind.Section
    @State private var search = ""
    @State private var order = Order.size
    @State private var selected: Set<String> = []
    @State private var closed: Set<String> = []

    private struct Group: Identifiable {
        let id: String
        let items: [SpaceItem]
        var freed: Int64 { items.freed }
    }

    var body: some View {
        let groups = groups
        List(selection: $selected) {
            ForEach(groups) { group in
                Section(isExpanded: Binding { !closed.contains(group.id) } set: { if $0 { closed.remove(group.id) } else { closed.insert(group.id) } }) {
                    ForEach(group.items) { item in SpaceRow(store: store, item: item, largest: groups.first?.items.first?.freed ?? 1).tag(item.id) }
                } header: { header(group) }
            }
        }
        .listStyle(.sidebar).scrollContentBackground(.hidden)
        .onKeyPress(.space) {
            store.toggle(selected)
            return .handled
        }
        // A row left in blue would look like it is still chosen.
        .onChange(of: store.marked.isEmpty) { _, isEmpty in if isEmpty { selected = [] } }
        .contextMenu(forSelectionType: String.self) { ids in menu(ids) } primaryAction: { store.toggle($0) }
        .searchable(text: $search, prompt: "Buscar por nombre, proyecto o carpeta")
        .toolbar {
            ToolbarItem { Picker("Orden", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }.help("Orden") }
        }
        .overlay { if groups.isEmpty { empty } }
        .navigationTitle(SpaceTerminal.name(section))
        .navigationSubtitle("\(SpaceText.bytes(store.items(in: section).filter(\.canChoose).freed)) se pueden liberar")
    }

    @ViewBuilder private var empty: some View {
        if !search.isEmpty { ContentUnavailableView.search(text: search) } else if store.isSearching { ProgressView("Buscando…") } else {
            if store.searchedAt == nil {
                ContentUnavailableView { Label("Todavía no se busca", systemImage: "magnifyingglass") } actions: { Button("Buscar") { store.look() }.buttonStyle(.borderedProminent) }
            } else { ContentUnavailableView("Nada que limpiar", systemImage: "checkmark.circle", description: Text("Aquí no quedó nada que ocupe espacio de más.")) }
        }
    }

    private var groups: [Group] {
        let words = search.trimmingCharacters(in: .whitespaces)
        let items = store.items(in: section).filter { words.isEmpty || "\($0.title) \($0.owner) \($0.kind.title) \($0.path ?? "")".localizedStandardContains(words) }
        return Dictionary(grouping: items) { section == .tools || section == .mac ? $0.kind.title : $0.owner }
            .map { Group(id: $0.key, items: $0.value.sorted(by: isBefore)) }
            .sorted { a, b in order == .size ? (a.freed, b.id) > (b.freed, a.id) : ((a.items.first?.lastUsed ?? .distantFuture), a.id) < ((b.items.first?.lastUsed ?? .distantFuture), b.id) }
    }

    private func isBefore(_ a: SpaceItem, _ b: SpaceItem) -> Bool {
        order == .size ? (a.freed, b.id) > (b.freed, a.id) : (a.lastUsed ?? .distantFuture, a.id) < (b.lastUsed ?? .distantFuture, b.id)
    }

    private func header(_ group: Group) -> some View {
        let some = group.items.filter(\.canChoose)
        return HStack {
            Text(group.id).font(.headline).foregroundStyle(.primary)
            if section == .projects, let used = group.items.first?.lastUsed { Text(SpaceText.age(used)).font(.subheadline).foregroundStyle(.secondary) }
            Spacer()
            Text(SpaceText.bytes(group.freed)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            if section != .apps, !some.isEmpty {
                let isOn = some.allSatisfy(store.isMarked)
                Button(isOn ? "Desmarcar" : "Elegir") { store.mark(some, !isOn) }.controlSize(.small).accessibilityLabel("\(isOn ? "Desmarcar" : "Elegir") todo lo de \(group.id)")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func menu(_ ids: Set<String>) -> some View {
        let some = ids.compactMap { store.items[$0] }
        if some.contains(where: \.canChoose) { Button(some.filter(\.canChoose).allSatisfy(store.isMarked) ? "Desmarcar" : "Elegir") { store.toggle(ids) } }
        let paths = some.compactMap(\.path)
        if !paths.isEmpty {
            Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(filePath: $0) }) }
            Button("Copiar ruta") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
            }
        }
        if some.count == 1, let folder = some.first?.checkout { Button("Abrir en la terminal") { SpaceRow.openTerminal(folder) } }
    }
}

struct SpaceRow: View {
    let store: SpaceStore
    let item: SpaceItem
    let largest: Int64

    var body: some View {
        HStack(spacing: 10) {
            if item.canChoose {
                Toggle(item.title, isOn: Binding { store.isMarked(item) } set: { store.mark([item], $0) }).labelsHidden().toggleStyle(.checkbox)
            } else {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).frame(width: 16).accessibilityLabel("Se queda")
            }
            if item.kind == .apps, let path = item.path { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.subheadline).foregroundStyle(item.isReady ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if item.kind == .worktrees { slim }
            Text(SpaceText.age(item.lastUsed)).font(.subheadline).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            size
        }
        .padding(.vertical, 3)
        .help([item.path.map(SpaceText.path), item.kind.comesBack].compactMap(\.self).joined(separator: "\n"))
    }

    private var detail: String {
        let kind = [.projects, .apps].contains(item.kind.section) || item.owner == item.kind.title ? item.kind.title : item.owner
        // The title of its group already says the repository.
        return [[.worktrees, .apps].contains(item.kind) ? nil : kind, item.note ?? "Listo para limpiar"].compactMap(\.self).joined(separator: " · ")
    }

    private var size: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if let size = item.size {
                Text(SpaceText.bytes(size.freed)).monospacedDigit()
                if size.isShared {
                    Text("ocupa \(SpaceText.bytes(size.used))").font(.caption).foregroundStyle(.secondary).help("Comparte archivos con otros proyectos: el resto se queda en el disco.")
                } else {
                    Capsule().fill(.quaternary).frame(width: 70, height: 4)
                        .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 70 * min(1, max(0.03, Double(size.freed) / Double(max(1, largest))))) }.accessibilityHidden(true)
                }
            } else if !item.paths.isEmpty {
                ProgressView().controlSize(.mini).accessibilityLabel("Midiendo")
            } else { Text("–").foregroundStyle(.secondary).accessibilityLabel("Sin medir") }
        }
        .frame(width: 100, alignment: .trailing)
    }

    /// A worktree in use, or with work in it, can still lose what is heavy.
    @ViewBuilder private var slim: some View {
        let heavy = store.heavy(in: item), freed = heavy.freed
        if freed >= 100_000_000, !store.isMarked(item) {
            let isOn = heavy.allSatisfy(store.isMarked)
            Button(isOn ? "Dejarlo completo" : "Adelgazar \(SpaceText.bytes(freed))") { store.mark(heavy, !isOn) }.controlSize(.small)
                .help("Quita dependencias y compilaciones, y deja el código, los cambios y la rama.")
        }
    }

    static func openTerminal(_ folder: String) {
        let apps = ["com.googlecode.iterm2", "com.apple.Terminal"].compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        guard let app = apps.first else { return }
        NSWorkspace.shared.open([URL(filePath: folder)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
