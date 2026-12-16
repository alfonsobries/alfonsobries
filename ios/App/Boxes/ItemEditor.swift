import PhotosUI
import SwiftUI

/// Putting something in a box: a photo, and the rest fills itself in. After
/// saving it is ready for the next thing, since boxes are filled in one go.
struct ItemEditor: View {
    let store: BoxStore
    let box: Box
    let item: Box.Item?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var quantity: Int
    @State private var notes: String
    @State private var target: String
    @State private var photo: UIImage?
    @State private var sticker: UIImage?
    @State private var upload: Task<String, Error>?
    @State private var work: Task<Void, Never>?
    @State private var isCutting = false
    @State private var isNaming = false
    @State private var wasLifted = false
    /// The person chose to keep the background.
    @State private var isWhole = false
    @State private var isTakingPhoto = false
    @State private var picked: PhotosPickerItem?
    @State private var isSaving = false
    @State private var saved = 0
    @State private var problem: String?
    @FocusState private var isWriting: Bool

    init(store: BoxStore, box: Box, item: Box.Item?) {
        self.store = store
        self.box = box
        self.item = item
        _name = State(initialValue: item?.name ?? "")
        _quantity = State(initialValue: item?.quantity ?? 1)
        _notes = State(initialValue: item?.notes ?? "")
        _target = State(initialValue: box.token)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { picture.frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(.init()) }

                Section {
                    HStack {
                        TextField(isNaming ? "Viendo qué es" : "¿Qué es?", text: $name).font(.title3).focused($isWriting).submitLabel(.done)
                        if isNaming { ProgressView() }
                    }
                    Stepper(value: $quantity, in: 1 ... 999) {
                        HStack { Text("Cantidad"); Spacer(); Text("\(quantity)").monospacedDigit().foregroundStyle(.secondary).contentTransition(.numericText(value: Double(quantity))) }
                    }
                }

                Section {
                    TextField("Nota (opcional)", text: $notes, axis: .vertical).lineLimit(1 ... 4)
                    if item != nil, store.boxes.count > 1 {
                        Picker("Caja", selection: $target) { ForEach(store.boxes) { Text("\($0.emoji) \($0.name)").tag($0.token) } }
                    }
                }

                if let item { Section { Button("Sacar de la caja", role: .destructive) { Task { await remove(item) } }.frame(maxWidth: .infinity) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(item == nil ? "Guardar en \(box.name)" : "Editar").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(saved > 0 ? "Listo" : "Cancelar", systemImage: "xmark") { dismiss() } }
                if item != nil { ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save(andContinue: false) } }.disabled(!isReady) } }
            }
            .safeAreaBar(edge: .bottom) { if item == nil { addButtons } }
            .fullScreenCover(isPresented: $isTakingPhoto) { Camera { use($0) }.ignoresSafeArea() }
            .onChange(of: picked) { _, choice in
                guard let choice else { return }
                picked = nil
                Task {
                    if let data = try? await choice.loadTransferable(type: Data.self), let image = UIImage(data: data) { use(image) } else { problem = "Esa foto no se pudo abrir." }
                }
            }
            .problem("No se pudo guardar", $problem)
            .sensoryFeedback(.success, trigger: saved)
            .interactiveDismissDisabled(isSaving)
        }
        .tint(.orange)
        .onAppear { if item == nil, Camera.isAvailable { isTakingPhoto = true } }
    }

    private var picture: some View {
        VStack(spacing: 14) {
            ZStack {
                if let sticker {
                    Image(uiImage: sticker).resizable().scaledToFit().shadow(color: .black.opacity(0.18), radius: 6, y: 4).transition(.scale(scale: 0.8).combined(with: .opacity))
                } else if let photo {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 190, height: 190).clipShape(.rect(cornerRadius: 28)).overlay { if isCutting { ProgressView().controlSize(.large).tint(.white) } }
                } else if let item, item.stickerUrl != nil {
                    Sticker(item: item, side: 200)
                } else {
                    RoundedRectangle(cornerRadius: 32, style: .continuous).fill(Color.orange.opacity(0.12)).overlay { Image(systemName: "camera").font(.system(size: 40, weight: .light)).foregroundStyle(.orange) }
                }
            }
            .frame(width: 200, height: 200)
            .animation(.bouncy, value: sticker)

            HStack(spacing: 10) {
                if Camera.isAvailable { Button("Tomar foto", systemImage: "camera") { isTakingPhoto = true } }
                PhotosPicker(selection: $picked, matching: .images) { Label("Elegir", systemImage: "photo") }
                if let photo, !isCutting, wasLifted || isWhole { Button(wasLifted ? "Foto completa" : "Recortar", systemImage: wasLifted ? "square" : "scissors") { cut(photo, lifting: !wasLifted) } }
            }
            .font(.subheadline).buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
        .padding(.vertical, 8)
    }

    private var addButtons: some View {
        VStack(spacing: 10) {
            if saved > 0 { Label(saved == 1 ? "Guardaste 1 cosa" : "Guardaste \(saved) cosas", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium)).foregroundStyle(.green).transition(.opacity) }
            HStack(spacing: 10) {
                Button { Task { await save(andContinue: false) } } label: { Text("Guardar").font(.headline).frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.glass)
                Button { Task { await save(andContinue: true) } } label: { HStack { if isSaving { ProgressView().tint(.white) }; Text("Guardar y otra").font(.headline) }.frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.glassProminent)
            }
            .disabled(!isReady)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .animation(.snappy, value: saved)
    }

    private var isReady: Bool { !name.trimmed.isEmpty && !isSaving && !isCutting }

    private func use(_ image: UIImage) {
        photo = image
        cut(image, lifting: true)
    }

    private func cut(_ image: UIImage, lifting: Bool) {
        work?.cancel()
        upload?.cancel()
        sticker = nil
        isCutting = true
        work = Task {
            let result = await StickerMaker.make(from: image, liftSubject: lifting)
            guard !Task.isCancelled else { return }
            isCutting = false
            guard let result else { return problem = "Esa foto no se pudo recortar. Prueba con otra." }
            sticker = UIImage(data: result.data)
            wasLifted = result.lifted
            isWhole = !lifting

            let store = store
            let sending = Task { try await store.upload(result.data) }
            upload = sending
            guard name.trimmed.isEmpty else { return }
            isNaming = true
            let suggestion: String? = if let path = try? await sending.value { await store.describe(path) } else { nil }
            isNaming = false
            // Whatever the person typed meanwhile wins.
            if !Task.isCancelled, name.trimmed.isEmpty, let suggestion { withAnimation { name = suggestion } }
        }
    }

    private func save(andContinue: Bool) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let path = try await upload?.value
            try await store.save(item, in: box.token, name: String(name.trimmed.prefix(80)), quantity: quantity, notes: notes.orNil, stickerPath: path, moveTo: target)
            saved += 1
            guard andContinue else { return dismiss() }
            reset()
        } catch {
            // The photo has to go up again on the next try.
            if let data = sticker?.pngData() { let store = store; upload = Task { try await store.upload(data) } }
            problem = error.localizedDescription
        }
    }

    private func reset() {
        work?.cancel()
        (name, quantity, notes, photo, sticker, upload, isNaming) = ("", 1, "", nil, nil, nil, false)
        if Camera.isAvailable { isTakingPhoto = true } else { isWriting = true }
    }

    private func remove(_ item: Box.Item) async {
        do { try await store.delete(item, in: box.token); dismiss() } catch { problem = error.localizedDescription }
    }
}
