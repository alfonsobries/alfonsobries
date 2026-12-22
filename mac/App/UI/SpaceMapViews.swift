import SwiftUI

/// Every folder at the size it takes. A click goes in; what is chosen joins the rest.
struct SpaceMapPage: View {
    let store: SpaceStore
    @State private var path = NSHomeDirectory()
    @State private var hovered: SpaceNode?

    var body: some View {
        Group {
            if let map = store.map {
                let node = map.root.find(path) ?? map.root
                VStack(spacing: 0) {
                    crumbs(node)
                    HSplitView {
                        Treemap(store: store, node: node, open: { path = $0.path }, hovered: $hovered).padding(10).frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                        list(node).frame(minWidth: 240, idealWidth: 290, maxWidth: 420)
                    }
                }
            } else { SpaceMapStart(store: store, title: "Mapa del disco", detail: "Mide todas tus carpetas para ver cuáles pesan más. Tarda unos minutos y puedes seguir usando la app.") }
        }
        .navigationTitle("Mapa")
    }

    private func crumbs(_ node: SpaceNode) -> some View {
        let parts = node.path.dropFirst(NSHomeDirectory().count).split(separator: "/").map(String.init)
        return HStack(spacing: 4) {
            Button("Atrás", systemImage: "chevron.left") { path = (node.path as NSString).deletingLastPathComponent }.labelStyle(.iconOnly).disabled(parts.isEmpty).keyboardShortcut("[")
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    Button("Tu carpeta") { path = NSHomeDirectory() }
                    ForEach(parts.indices, id: \.self) { index in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Button(parts[index]) { path = NSHomeDirectory() + "/" + parts[...index].joined(separator: "/") }
                    }
                }
            }
            .scrollIndicators(.never)
            Text(hovered.map { "\($0.name)  \(SpaceText.bytes($0.size))" } ?? SpaceText.bytes(node.size)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            if store.isMapping { ProgressView().controlSize(.small) } else { Button("Medir otra vez", systemImage: "arrow.clockwise") { store.makeMap() }.labelStyle(.iconOnly).help("Medir otra vez") }
        }
        .buttonStyle(.borderless).padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func list(_ node: SpaceNode) -> some View {
        List {
            ForEach(node.children) { child in
                HStack(spacing: 8) {
                    Toggle(child.name, isOn: Binding { store.isMarked(path: child.path) } set: { _ in store.toggle(path: child.path, size: child.size, modified: child.modified) }).labelsHidden().toggleStyle(.checkbox)
                    Button { if child.isFolder { path = child.path } } label: {
                        HStack {
                            Image(systemName: child.isFolder ? "folder.fill" : "doc").foregroundStyle(child.isFolder ? .blue : .secondary).frame(width: 18)
                            Text(child.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(SpaceText.bytes(child.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .contextMenu { NodeMenu(store: store, node: child) }
            }
            let rest = node.size - node.children.reduce(0) { $0 + $1.size }
            if rest > 1_000_000 { HStack { Text("Cosas chicas"); Spacer(); Text(SpaceText.bytes(rest)).monospacedDigit() }.foregroundStyle(.secondary) }
        }
        .listStyle(.inset)
    }
}

private struct NodeMenu: View {
    let store: SpaceStore
    let node: SpaceNode

    var body: some View {
        Button(store.isMarked(path: node.path) ? "Desmarcar" : "Elegir") { store.toggle(path: node.path, size: node.size, modified: node.modified) }
        Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: node.path)]) }
    }
}

struct SpaceMapStart: View {
    let store: SpaceStore
    let title: String
    let detail: String

    var body: some View {
        if store.isMapping {
            VStack(spacing: 10) {
                ProgressView()
                Text("\(store.mapped.formatted(.number.locale(Format.locale))) archivos").monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 16) {
                ContentUnavailableView { Label(title, systemImage: "square.grid.3x3.topleft.filled") } description: { Text(detail) } actions: {
                    Button("Medir") { store.makeMap() }.buttonStyle(.borderedProminent)
                }
                .fixedSize(horizontal: false, vertical: true)
                if !store.hasFullAccess { FullAccessNotice().frame(maxWidth: 560) }
            }
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct Treemap: View {
    let store: SpaceStore
    let node: SpaceNode
    let open: (SpaceNode) -> Void
    @Binding var hovered: SpaceNode?

    var body: some View {
        // More than these are too small to read or to click.
        let nodes = Array(node.children.prefix(60))
        GeometryReader { area in
            let places = TreemapLayout.squares(nodes.map { Double($0.size) }, in: CGRect(origin: .zero, size: area.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(nodes, places)), id: \.0.id) { node, place in
                    let isOn = store.isMarked(path: node.path)
                    Button { if node.isFolder { open(node) } else { store.toggle(path: node.path, size: node.size, modified: node.modified) } } label: {
                        RoundedRectangle(cornerRadius: 6).fill(color(node).gradient.opacity(hovered?.id == node.id ? 1 : 0.8))
                            .overlay { if isOn { RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 3) } }
                            .overlay(alignment: .topLeading) {
                                if place.width > 64, place.height > 34 {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(node.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                                        Text(SpaceText.bytes(node.size)).font(.caption).monospacedDigit()
                                    }
                                    .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 1, y: 1).padding(7)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(0, place.width - 2), height: max(0, place.height - 2)).offset(x: place.minX, y: place.minY)
                    .onHover { hovered = $0 ? node : hovered?.id == node.id ? nil : hovered }
                    .contextMenu { NodeMenu(store: store, node: node) }
                    .help("\(node.name)\n\(SpaceText.bytes(node.size)) · \(SpaceText.age(node.modified))")
                    .accessibilityLabel("\(node.name), \(SpaceText.bytes(node.size))").accessibilityHint(node.isFolder ? "Abre la carpeta" : "La elige")
                }
            }
        }
        .overlay { if nodes.isEmpty { ContentUnavailableView("Solo hay cosas chicas", systemImage: "square.dashed", description: Text("Nada de aquí pesa más de 20 MB.")) } }
    }

    /// The same folder keeps its color everywhere.
    private func color(_ node: SpaceNode) -> Color {
        if !node.isFolder { return .gray }
        let colors: [Color] = [.blue, .purple, .teal, .indigo, .green, .orange, .pink, .cyan, .brown]
        return colors[node.name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % colors.count]
    }
}

/// Splits a rectangle in parts as square as they can be (Bruls, Huizing and van Wijk).
nonisolated enum TreemapLayout {
    static func squares(_ sizes: [Double], in area: CGRect) -> [CGRect] {
        let total = sizes.reduce(0, +)
        guard total > 0, area.width > 0, area.height > 0 else { return sizes.map { _ in .zero } }
        let scale = area.width * area.height / total
        let areas = sizes.map { $0 * scale }
        var places: [CGRect] = [], left = area, start = 0
        while start < areas.count {
            let side = min(left.width, left.height)
            var end = start + 1, sum = areas[start]
            while end < areas.count, worst(areas[start ... end], sum + areas[end], side) <= worst(areas[start ..< end], sum, side) {
                sum += areas[end]
                end += 1
            }
            let thickness = side > 0 ? sum / side : 0
            let isColumn = left.width >= left.height
            var offset = 0.0
            for value in areas[start ..< end] {
                let length = thickness > 0 ? value / thickness : 0
                places.append(isColumn ? CGRect(x: left.minX, y: left.minY + offset, width: thickness, height: length) : CGRect(x: left.minX + offset, y: left.minY, width: length, height: thickness))
                offset += length
            }
            left = isColumn ? CGRect(x: left.minX + thickness, y: left.minY, width: max(0, left.width - thickness), height: left.height)
                : CGRect(x: left.minX, y: left.minY + thickness, width: left.width, height: max(0, left.height - thickness))
            start = end
        }
        return places
    }

    private static func worst(_ row: ArraySlice<Double>, _ sum: Double, _ side: Double) -> Double {
        guard let largest = row.max(), let smallest = row.min(), smallest > 0, sum > 0 else { return .infinity }
        return max(side * side * largest / (sum * sum), sum * sum / (side * side * smallest))
    }
}

// MARK: - Files

/// Personal files: the biggest, the forgotten ones, and those that are twice.
struct SpaceFiles: View {
    enum Kind: String, CaseIterable { case big = "Más pesados", old = "Sin cambios en un año", repeated = "Repetidos" }

    let store: SpaceStore
    @State private var kind = Kind.big

    var body: some View {
        Group {
            if let map = store.map {
                VStack(spacing: 0) {
                    Picker("Ver", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden().padding(12)
                    switch kind {
                    case .big: list(Array(map.files.prefix(300)))
                    case .old: list(Array(map.files.filter { $0.modified < Date.now.addingTimeInterval(-365 * 86400) }.prefix(300)))
                    case .repeated: repeated
                    }
                }
            } else { SpaceMapStart(store: store, title: "Tus archivos", detail: "Busca los más pesados, los que no cambian hace un año y los repetidos. Tarda unos minutos y puedes seguir usando la app.") }
        }
        .navigationTitle("Archivos")
    }

    private func list(_ files: [BigFile]) -> some View {
        List(files) { FileRow(store: store, file: $0) }
            .overlay { if files.isEmpty { ContentUnavailableView("No hay ninguno", systemImage: "doc", description: Text("Solo se listan los de más de 10 MB.")) } }
    }

    @ViewBuilder private var repeated: some View {
        if let groups = store.repeated {
            List {
                ForEach(groups, id: \.first?.id) { group in
                    Section {
                        ForEach(group) { FileRow(store: store, file: $0) }
                    } header: {
                        HStack {
                            Text("\(group[0].name) · \(group.count) iguales")
                            Spacer()
                            Button("Dejar solo el más viejo") { for file in group.dropFirst() where !store.isMarked(path: file.path) { store.toggle(path: file.path, size: file.size, modified: file.modified) } }.controlSize(.small)
                        }
                    }
                }
            }
            .overlay { if groups.isEmpty { ContentUnavailableView("No hay repetidos", systemImage: "doc.on.doc", description: Text("Se comparan los de más de 10 MB.")) } }
        } else { ProgressView("Comparando archivos…").frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

private struct FileRow: View {
    let store: SpaceStore
    let file: BigFile

    var body: some View {
        HStack(spacing: 10) {
            Toggle(file.name, isOn: Binding { store.isMarked(path: file.path) } set: { _ in store.toggle(path: file.path, size: file.size, modified: file.modified) }).labelsHidden().toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Text(SpaceText.path((file.path as NSString).deletingLastPathComponent)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(SpaceText.age(file.modified)).font(.subheadline).foregroundStyle(.secondary)
            Text(SpaceText.bytes(file.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
        }
        .contextMenu { Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: file.path)]) } }
    }
}

// MARK: - Menu bar

/// The disk and the memory of this Mac, side by side.
struct MacCard: View {
    let space: SpaceStore
    let memory: MemoryStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 8) {
            tile("internaldrive.fill", "Espacio", "\(SpaceText.bytes(space.space.free)) libres", 1 - Double(space.space.free) / Double(max(1, space.space.total)), space.isLow, .summary)
            tile("memorychip.fill", "Memoria", memory.status.title, Double(memory.status.used) / Double(max(1, memory.status.total)), memory.status.isLow, .memory)
        }
        .task {
            // Reading both takes nothing, and only while the menu is open.
            while !Task.isCancelled {
                space.refresh()
                memory.refreshStatus()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func tile(_ icon: String, _ title: String, _ detail: String, _ part: Double, _ isLow: Bool, _ place: SpaceWindow.Place) -> some View {
        Button {
            space.place = place
            openWindow(id: "espacio")
            NSApp.activate()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label(title, systemImage: icon).foregroundStyle(isLow ? .orange : .primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                ProgressView(value: min(1, max(0, part))).tint(isLow ? .orange : .blue).controlSize(.small).accessibilityHidden(true)
            }
            .panelCard().contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Abre los detalles")
    }
}
