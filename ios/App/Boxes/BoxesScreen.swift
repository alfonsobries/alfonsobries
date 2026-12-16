import SwiftUI

struct BoxesScreen: View {
    @Bindable var store: BoxStore
    @Environment(Router.self) private var router
    @State private var path: [String] = []
    @State private var search = ""
    @State private var sheet: Sheet?
    @Namespace private var namespace

    enum Sheet: String, Identifiable { case new, scan, labels; var id: String { rawValue } }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 14), count: typeSize.isAccessibilitySize ? 1 : 2) }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !search.trimmed.isEmpty { results }
                else if store.boxes.isEmpty { empty }
                else { grid }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Cajas")
            .searchable(text: $search, prompt: "¿Qué estás buscando?")
            .toolbar {
                CloseAppButton()
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Escanear etiqueta", systemImage: "qrcode.viewfinder") { sheet = .scan }
                    Button("Imprimir etiquetas", systemImage: "printer") { sheet = .labels }.disabled(store.boxes.isEmpty)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { Button("Caja nueva", systemImage: "plus") { sheet = .new } }
            }
            .navigationDestination(for: String.self) { token in
                BoxScreen(store: store, token: token).navigationTransition(.zoom(sourceID: token, in: namespace))
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .new: BoxEditor(store: store, box: nil) { path = [$0.token] }
            case .scan: ScannerSheet { router.boxToken = $0 }
            case .labels: LabelsSheet(store: store, selected: Set(store.boxes.map(\.token)))
            }
        }
        .problem("No se pudo guardar", $store.problem)
        .task { await store.refresh() }
        .task(id: router.boxToken) { await openScanned() }
    }

    private var grid: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.failure != nil { StaleBanner() }
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(store.boxes) { box in
                        NavigationLink(value: box.token) { BoxCard(box: box) }
                            .buttonStyle(.pressable)
                            .matchedTransitionSource(id: box.token, in: namespace) { $0.clipShape(.rect(cornerRadius: 26, style: .continuous)) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
    }

    private var results: some View {
        let term = search.trimmed
        let items = store.matches(term)
        let boxes = store.boxes.filter { "\($0.name) \($0.location ?? "")".localizedStandardContains(term) }

        return List {
            if !items.isEmpty {
                Section("Cosas") {
                    ForEach(items) { match in
                        NavigationLink(value: match.box.token) {
                            HStack(spacing: 14) {
                                Sticker(item: match.item, side: 52).frame(width: 52, height: 52)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(match.item.name).font(.headline)
                                    Text("En \(match.box.emoji) \(match.box.name)" + (match.box.location.map { ", \($0)" } ?? "")).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            if !boxes.isEmpty {
                Section("Cajas") {
                    ForEach(boxes) { box in NavigationLink(value: box.token) { Label { Text(box.name) } icon: { Text(box.emoji) } } }
                }
            }
        }
        .overlay { if items.isEmpty, boxes.isEmpty { ContentUnavailableView("No está en ninguna caja", systemImage: "magnifyingglass", description: Text("Prueba con otra palabra.")) } }
    }

    @ViewBuilder private var empty: some View {
        if let failure = store.failure {
            FailureView(message: failure) { await store.refresh() }
        } else if store.isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label { Text("Tu primera caja") } icon: { AppIcon(app: .boxes, size: 96) }
            } description: {
                Text("Ponle nombre, agrega lo que guardas con una foto y pégale su etiqueta. Luego buscas aquí y te dice dónde está.")
            } actions: {
                Button { sheet = .new } label: { Text("Crear caja").font(.headline).frame(minWidth: 150, minHeight: 34) }.buttonStyle(.glassProminent)
            }
        }
    }

    private func openScanned() async {
        guard let token = router.boxToken else { return }
        router.boxToken = nil
        if store.box(token) == nil { await store.refresh() }
        if store.box(token) != nil { path = [token] } else { store.problem = "Esa etiqueta es de una caja que ya no existe." }
    }
}

/// A box with its contents peeking out.
struct BoxCard: View {
    let box: Box

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                let stickers = box.items.filter { $0.stickerUrl != nil }.prefix(3)
                if stickers.isEmpty {
                    Text(box.emoji).font(.system(size: 58))
                } else {
                    ForEach(Array(stickers.enumerated()), id: \.element.id) { index, item in
                        let spread = CGFloat(index) - CGFloat(stickers.count - 1) / 2
                        Sticker(item: item, side: 84).frame(width: 78, height: 78).rotationEffect(.degrees(spread * 10)).offset(x: spread * 40, y: abs(spread) * 7).zIndex(-abs(spread))
                    }
                }
            }
            .frame(maxWidth: .infinity).frame(height: 98)

            VStack(alignment: .leading, spacing: 2) {
                Text(box.items.contains { $0.stickerUrl != nil } ? "\(box.emoji) \(box.name)" : box.name).font(.headline).lineLimit(1).minimumScaleFactor(0.82)
                Text([box.location, box.count == 0 ? "Vacía" : "\(box.count)"].compactMap(\.self).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityLabel([box.location, box.count == 1 ? "1 cosa" : "\(box.count) cosas"].compactMap(\.self).joined(separator: ", "))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct Sticker: View {
    let item: Box.Item
    var side: CGFloat = 120

    var body: some View {
        if let url = item.stickerUrl {
            RemoteImage(url: url, side: side, contentMode: .fit) { RoundedRectangle(cornerRadius: side * 0.2).fill(Color(.tertiarySystemFill)) }
                .shadow(color: .black.opacity(0.16), radius: 3, y: 2)
        } else {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous).fill(Color.orange.opacity(0.14))
                .overlay { Text(item.name.prefix(1).uppercased()).font(.system(size: side * 0.4, weight: .bold, design: .rounded)).foregroundStyle(.orange) }
        }
    }
}
