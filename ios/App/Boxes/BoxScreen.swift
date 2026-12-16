import SwiftUI

struct BoxScreen: View {
    @Bindable var store: BoxStore
    let token: String
    @State private var sheet: Sheet?
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    enum Sheet: Identifiable {
        case add, item(Box.Item), edit, labels
        var id: String { switch self { case .add: "add"; case let .item(item): "\(item.id)"; case .edit: "edit"; case .labels: "labels" } }
    }

    private let columns = [GridItem(.adaptive(minimum: 102), spacing: 12, alignment: .top)]

    var body: some View {
        if let box = store.box(token) {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 6) {
                        Text(box.emoji).font(.system(size: 72))
                        Text(box.name).font(.largeTitle.weight(.bold)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                        if let location = box.location { Label(location, systemImage: "mappin.and.ellipse").foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity)

                    if box.items.isEmpty {
                        VStack(spacing: 8) {
                            Text("Está vacía").font(.headline)
                            Text("Tómale foto a cada cosa que guardes y se vuelve una calcomanía.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 40).padding(.top, 30)
                    } else {
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(box.items) { item in
                                Button { sheet = .item(item) } label: { ItemCell(item: item) }.buttonStyle(.pressable)
                                    .contextMenu {
                                        Button("Editar", systemImage: "pencil") { sheet = .item(item) }
                                        Button("Sacar de la caja", systemImage: "trash", role: .destructive) { remove(item) }
                                    }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .animation(.snappy, value: box.items)
            }
            .background(Color(.systemGroupedBackground))
            .refreshable { await store.refresh() }
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button { sheet = .add } label: { Label("Guardar algo", systemImage: "camera.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 40) }
                    .buttonStyle(.glassProminent).tint(.orange).padding(.horizontal, 24).padding(.bottom, 8)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Más", systemImage: "ellipsis") {
                        Button("Editar caja", systemImage: "pencil") { sheet = .edit }
                        Button("Imprimir etiqueta", systemImage: "printer") { sheet = .labels }
                        ShareLink(item: box.publicUrl) { Label("Compartir lista", systemImage: "square.and.arrow.up") }
                        Divider()
                        Button("Borrar caja", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
            .confirmationDialog("¿Borrar \(box.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Borrar caja", role: .destructive) { remove(box) }
            } message: { Text(box.items.isEmpty ? "Su etiqueta dejará de funcionar." : "También se borra la lista de lo que tiene, y su etiqueta dejará de funcionar.") }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .add: ItemEditor(store: store, box: box, item: nil)
                case let .item(item): ItemEditor(store: store, box: box, item: item)
                case .edit: BoxEditor(store: store, box: box)
                case .labels: LabelsSheet(store: store, selected: [box.token])
                }
            }
        } else {
            ContentUnavailableView("Esta caja ya no existe", systemImage: "shippingbox")
        }
    }

    private func remove(_ item: Box.Item) {
        Task { do { try await store.delete(item, in: token) } catch { store.problem = error.localizedDescription } }
    }

    private func remove(_ box: Box) {
        Task { do { try await store.delete(box); dismiss() } catch { store.problem = error.localizedDescription } }
    }
}

private struct ItemCell: View {
    let item: Box.Item

    var body: some View {
        VStack(spacing: 8) {
            Sticker(item: item, side: 100).frame(width: 92, height: 92)
                .overlay(alignment: .topTrailing) {
                    if item.quantity > 1 {
                        Text("\(item.quantity)").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 7).frame(minWidth: 24, minHeight: 24).background(.orange, in: .capsule).offset(x: 6, y: -6)
                    }
                }
            Text(item.name).font(.footnote.weight(.medium)).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.quantity > 1 ? "\(item.name), \(item.quantity)" : item.name)
    }
}

struct BoxEditor: View {
    let store: BoxStore
    let box: Box?
    var onSave: (Box) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var location: String
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isNaming: Bool

    init(store: BoxStore, box: Box?, onSave: @escaping (Box) -> Void = { _ in }) {
        self.store = store
        self.box = box
        self.onSave = onSave
        _name = State(initialValue: box?.name ?? "")
        _emoji = State(initialValue: box?.emoji ?? "📦")
        _location = State(initialValue: box?.location ?? "")
    }

    private let ideas = ["📦", "🎄", "🧸", "🧰", "🔌", "👕", "📚", "🏕️", "🍳", "💊", "🎨", "📁"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        EmojiField(emoji: $emoji, size: 96)
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(ideas, id: \.self) { idea in
                                    Button { emoji = idea } label: { Text(idea).font(.title2).frame(width: 44, height: 44).background(emoji == idea ? Color.orange.opacity(0.2) : .clear, in: .circle) }.buttonStyle(.plain)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(.init())
                }
                Section { TextField("¿Qué guardas aquí?", text: $name).font(.title3).focused($isNaming).submitLabel(.done) } footer: { Text("Por ejemplo: Navidad, Herramientas, Cables.") }
                Section {
                    TextField("¿Dónde está? (opcional)", text: $location)
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal) { HStack { ForEach(suggestions, id: \.self) { place in Button(place) { location = place }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline) } } }.scrollIndicators(.hidden)
                    }
                }
            }
            .navigationTitle(box == nil ? "Caja nueva" : "Editar caja").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(name.trimmed.isEmpty || isSaving) }
            }
            .problem("No se pudo guardar", $problem)
        }
        .tint(.orange)
        .onAppear { if box == nil { isNaming = true } }
    }

    private var suggestions: [String] { store.locations.filter { $0 != location } }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await store.save(box, name: String(name.trimmed.prefix(60)), emoji: emoji, location: location.orNil)
            dismiss()
            onSave(saved)
        } catch { problem = error.localizedDescription }
    }
}
