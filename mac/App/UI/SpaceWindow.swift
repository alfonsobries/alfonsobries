import SwiftUI

/// Everything that takes space, to choose by hand what goes.
struct SpaceWindow: View {
    enum Place: Hashable { case summary, section(SpaceKind.Section), map, history, memory }

    @Bindable var store: SpaceStore
    @State private var isReviewing = false

    var body: some View {
        NavigationSplitView {
            List(selection: $store.place) {
                Label("Resumen", systemImage: "gauge.with.needle").tag(Place.summary)
                Section("Para trabajar") {
                    row(.worktrees, "Worktrees", "arrow.triangle.branch")
                    row(.projects, "Proyectos", "folder")
                    row(.tools, "Herramientas", "hammer")
                }
                Section("Tu Mac") {
                    row(.mac, "Sistema", "macwindow")
                    row(.apps, "Apps", "square.grid.2x2")
                    Label("Archivos", systemImage: "doc").tag(Place.section(.files))
                    Label("Mapa", systemImage: "square.grid.3x3.topleft.filled").tag(Place.map)
                }
                Label("Historial", systemImage: "clock.arrow.circlepath").tag(Place.history)
                Section("Memoria") { Label("Qué está abierto", systemImage: "memorychip").tag(Place.memory) }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 215)
        } detail: {
            Group {
                switch store.place ?? .summary {
                case .summary: SpaceSummary(store: store) { store.place = $0 }
                case .section(.files): SpaceFiles(store: store)
                case let .section(section): SpaceList(store: store, section: section).id(section)
                case .map: SpaceMapPage(store: store)
                case .history: SpaceHistoryPage(store: store)
                case .memory: MemoryPage(store: .shared)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !store.marked.isEmpty, store.place != .memory { basket } }
            .animation(.snappy(duration: 0.2), value: store.marked.isEmpty)
            .toolbar {
                if store.place != .memory { ToolbarItem(placement: .primaryAction) {
                    if store.isSearching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).accessibilityLabel("Buscando")
                            Button("Detener") { store.stopLooking() }
                        }
                        .padding(.horizontal, 6)
                    } else {
                        Menu("Buscar", systemImage: "arrow.clockwise") {
                            Button("Búsqueda rápida: mide solo lo nuevo") { store.look() }.keyboardShortcut("r")
                            Button("Búsqueda profunda: mide todo otra vez") { store.look(isDeep: true) }.keyboardShortcut("r", modifiers: [.command, .shift])
                        } primaryAction: { store.look() }
                            .help("Buscar qué ocupa espacio").disabled(store.isCleaning)
                    }
                } }
            }
        }
        .onAppear { store.openWindow() }
        .onDisappear { store.closeWindow() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refresh() }
        .sheet(isPresented: $isReviewing) { SpaceReview(store: store) }
        .alert("No se puede elegir", isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text(store.problem ?? "")
        }
    }

    private func row(_ section: SpaceKind.Section, _ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).badge(Text(SpaceText.bytes(store.items(in: section).filter(\.canChoose).freed)).monospacedDigit()).tag(Place.section(section))
    }

    private var basket: some View {
        HStack(spacing: 12) {
            Image(systemName: "basket.fill").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(store.chosen.count == 1 ? "1 elegida" : "\(store.chosen.count) elegidas").font(.headline)
                Text("Al menos \(SpaceText.bytes(store.chosen.freed))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            Spacer()
            Button("Desmarcar todo") { store.clearChoice() }
            Button("Revisar y borrar…") { isReviewing = true }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .transition(.move(edge: .bottom))
    }
}

// MARK: - Summary

private struct SpaceSummary: View {
    let store: SpaceStore
    let open: (SpaceWindow.Place) -> Void

    private static let parts: [(SpaceKind.Section, String, String, Color)] = [
        (.worktrees, "Worktrees", "Copias de tus repositorios para trabajar en varias ramas", .purple), (.projects, "Proyectos", "Dependencias y compilaciones que se crean otra vez", .blue),
        (.tools, "Herramientas", "Xcode, simuladores, paquetes, Docker y modelos de IA", .teal), (.mac, "Sistema", "Cachés, registros, instaladores y Papelera", .orange), (.apps, "Apps", "Instaladas, con lo que guardan", .pink),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                bar
                if !store.hasFullAccess { FullAccessNotice() }
                if store.searchedAt == nil, !store.isSearching { startCard } else { readyCard }
                VStack(spacing: 0) {
                    ForEach(Self.parts, id: \.0) { section, title, detail, color in
                        Button { open(.section(section)) } label: {
                            HStack(spacing: 12) {
                                Circle().fill(color).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(title)
                                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(SpaceText.bytes(size(section))).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 10).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if section != .apps { Divider() }
                    }
                }
                .padding(.horizontal, 14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
                SpaceRootsCard(store: store)
            }
            .padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .navigationTitle("Espacio")
    }

    private func size(_ section: SpaceKind.Section) -> Int64 { store.items(in: section).filter(\.canChoose).freed }

    private var bar: some View {
        let total = max(1, store.space.total)
        // What is in a worktree is part of it, and here nothing counts twice.
        let worktrees = Set(store.items(in: .worktrees).compactMap(\.checkout))
        let sizes = Self.parts.map { part in (part.3, store.items(in: part.0).filter { part.0 == .worktrees || !($0.checkout.map(worktrees.contains) ?? false) }.reduce(0) { $0 + $1.freed }) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(SpaceText.bytes(store.space.free)).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(store.isLow ? .orange : .primary).contentTransition(.numericText())
                Text("libres de \(SpaceText.bytes(store.space.total))").foregroundStyle(.secondary)
            }
            GeometryReader { area in
                HStack(spacing: 1) {
                    ForEach(sizes.indices, id: \.self) { index in
                        Rectangle().fill(sizes[index].0).frame(width: area.size.width * min(1, Double(sizes[index].1) / Double(total)))
                    }
                    Rectangle().fill(.secondary.opacity(0.45)).frame(width: area.size.width * max(0, Double(total - store.space.free - sizes.reduce(0) { $0 + $1.1 }) / Double(total)))
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 18).background(.quaternary).clipShape(.rect(cornerRadius: 6))
            .accessibilityElement().accessibilityLabel("Disco").accessibilityValue("\(SpaceText.bytes(store.space.free)) libres de \(SpaceText.bytes(store.space.total))")
        }
    }

    private var startCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.title).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Busca qué puedes borrar").font(.headline)
                Text("Tarda unos minutos, sin quitarle velocidad a lo que tengas abierto. Solo busca cuando lo pides.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Buscar") { store.look() }.buttonStyle(.borderedProminent)
        }
        .padding(14).background(.tint.opacity(0.1), in: .rect(cornerRadius: 14))
    }

    private var readyCard: some View {
        let ready = store.ready, isMarked = !ready.isEmpty && ready.allSatisfy(store.isMarked)
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.title).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.isSearching ? "Buscando… \(SpaceText.bytes(ready.freed)) hasta ahora" : "\(SpaceText.bytes(ready.freed)) listos para limpiar").font(.headline).monospacedDigit().contentTransition(.numericText())
                Text("Se crea otra vez solo y no lo usaste en la última semana.\(store.isSearching ? "" : store.searchedAt.map { " Buscado \(SpaceText.age($0))." } ?? "")").foregroundStyle(.secondary)
            }
            Spacer()
            Menu("Necesito…") {
                ForEach([25, 50, 100, 200], id: \.self) { size in Button("Liberar \(size) GB") { store.choose(toFree: Int64(size) * 1_000_000_000) } }
            }
            .fixedSize().disabled(store.isSearching).help("Elige por ti lo que menos cuesta volver a crear")
            Button(isMarked ? "Desmarcar" : "Elegir todo") { store.mark(ready, !isMarked) }.disabled(ready.isEmpty)
        }
        .padding(14).background(.green.opacity(0.12), in: .rect(cornerRadius: 14))
    }
}

struct FullAccessNotice: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Falta el acceso total al disco").font(.headline)
                Text("Sin él no se ven la Papelera, los respaldos y otras carpetas. Prende Alfonso en la lista y vuelve a abrir la app.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Dar acceso") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
        }
        .padding(14).background(.orange.opacity(0.12), in: .rect(cornerRadius: 14))
    }
}

private struct SpaceRootsCard: View {
    let store: SpaceStore
    @State private var added = SpaceRoots.added
    @State private var isPicking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Dónde se buscan proyectos").font(.headline)
                Spacer()
                Button("Agregar carpeta…") { isPicking = true }
            }
            ForEach(SpaceRoots.usual + added.filter { !SpaceRoots.usual.contains($0) }, id: \.self) { path in
                HStack {
                    Label(SpaceText.path(path), systemImage: "folder").foregroundStyle(.secondary)
                    Spacer()
                    if added.contains(path) {
                        Button("Quitar", systemImage: "minus.circle") { save(added.filter { $0 != path }) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            let paths = ((try? result.get()) ?? []).map(\.path)
            save(added + paths.filter { !SpaceRoots.all.contains($0) })
        }
    }

    private func save(_ paths: [String]) {
        SpaceRoots.added = paths
        added = paths
        store.look()
    }
}

// MARK: - Review

/// The last look: what goes for good, what goes to the Trash, and how it ended.
private struct SpaceReview: View {
    let store: SpaceStore
    @Environment(\.dismiss) private var dismiss
    /// Everything measured together: files that share blocks free them only when
    /// the last one goes.
    @State private var together: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch store.work {
            case .idle: review
            case let .cleaning(done, total, title):
                Text("Limpiando").font(.title2.weight(.semibold))
                ProgressView(value: Double(done), total: Double(total)) { Text(title).lineLimit(1).truncationMode(.middle) } currentValueLabel: { Text("\(done) de \(total)").monospacedDigit() }
                Spacer()
            case let .finished(freed, trashed, problems): finished(freed, trashed, problems)
            }
        }
        .padding(20).frame(width: 620, height: 520)
        .interactiveDismissDisabled(store.isCleaning)
        .task(id: store.marked) { await measure() }
    }

    @ViewBuilder private var review: some View {
        let chosen = SpaceItem.inOrder(store.chosen)
        let trash = chosen.filter(\.goesToTrash), gone = chosen.filter { !$0.goesToTrash }
        Text("Revisa antes de liberar").font(.title2.weight(.semibold))
        List {
            if !gone.isEmpty { Section("Se borra de una vez") { ForEach(gone, content: row) } }
            if !trash.isEmpty { Section("Va a la Papelera: libera espacio cuando la vacíes") { ForEach(trash, content: row) } }
        }
        .listStyle(.inset).clipShape(.rect(cornerRadius: 10))
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(together == nil ? "Al menos \(SpaceText.bytes(gone.freed))" : SpaceText.bytes(together ?? 0)).font(.headline).monospacedDigit()
                Text(together == nil ? "Midiendo lo que comparten…" : "Es lo que se libera").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            // Return doesn't press it: deleting takes a click or its own shortcut.
            Button(gone.isEmpty ? "Mover a la Papelera" : "Borrar", role: .destructive) { Task { await store.clean() } }.buttonStyle(.borderedProminent).tint(.red).keyboardShortcut(.delete, modifiers: .command).disabled(chosen.isEmpty)
        }
    }

    private func row(_ item: SpaceItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.kind.section == .projects ? "\(item.owner)/\(item.title)" : item.title).lineLimit(1).truncationMode(.middle)
                Text([item.note, item.kind.comesBack].compactMap(\.self).joined(separator: ". ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Text(item.size.map { SpaceText.bytes($0.freed) } ?? "").monospacedDigit().foregroundStyle(.secondary)
            Button("Quitar de la lista", systemImage: "minus.circle") { store.mark([item], false) }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .help(item.paths.prefix(8).map(SpaceText.path).joined(separator: "\n"))
    }

    @ViewBuilder private func finished(_ freed: Int64, _ trashed: Int, _ problems: [String]) -> some View {
        VStack(spacing: 8) {
            Image(systemName: problems.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(problems.isEmpty ? .green : .orange)
            Text("Se liberaron \(SpaceText.bytes(freed))").font(.title2.weight(.semibold)).monospacedDigit()
            Text("Quedan \(SpaceText.bytes(store.space.free)) libres.").foregroundStyle(.secondary)
            if trashed > 0 { Text(trashed == 1 ? "1 cosa está en la Papelera. Puedes regresarla desde Historial." : "\(trashed) cosas están en la Papelera. Puedes regresarlas desde Historial.").foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity).padding(.top, 20)
        if problems.isEmpty { Spacer() } else {
            Text("No se pudo con esto").font(.headline)
            List(problems, id: \.self) { Text($0).textSelection(.enabled) }.listStyle(.inset)
        }
        HStack { Spacer(); Button("Listo") { dismiss(); store.finish() }.keyboardShortcut(.defaultAction) }
    }

    private func measure() async {
        together = nil
        let gone = SpaceItem.inOrder(store.chosen).filter { !$0.goesToTrash }
        let paths = gone.flatMap(\.paths)
        // Without paths, its tool already said how much.
        let rest = gone.filter(\.paths.isEmpty).reduce(0) { $0 + $1.freed }
        let size = await Self.measure(paths)
        if !Task.isCancelled { together = size + rest }
    }

    @concurrent nonisolated private static func measure(_ paths: [String]) async -> Int64 { DiskMeter.measure(paths).freed }
}

// MARK: - History

private struct SpaceHistoryPage: View {
    let store: SpaceStore

    var body: some View {
        let days = Dictionary(grouping: store.records.reversed()) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        List {
            ForEach(days, id: \.key) { day, records in
                Section("\(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Format.locale))) · \(SpaceText.bytes(records.reduce(0) { $0 + $1.freed }))") {
                    ForEach(records) { record in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(record.title).lineLimit(1).truncationMode(.middle)
                                Text("\(record.kind.title) · \(record.owner)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if record.trashed.isEmpty { Text(SpaceText.bytes(record.freed)).monospacedDigit().foregroundStyle(.secondary) } else { Button("Regresar") { store.restore(record) } }
                        }
                    }
                }
            }
        }
        .overlay { if store.records.isEmpty { ContentUnavailableView("Todavía no limpias nada", systemImage: "clock.arrow.circlepath", description: Text("Aquí queda lo que borres, y lo que esté en la Papelera se puede regresar.")) } }
        .navigationTitle("Historial")
        .navigationSubtitle(store.records.isEmpty ? "" : "\(SpaceText.bytes(store.records.reduce(0) { $0 + $1.freed })) en total")
    }
}
