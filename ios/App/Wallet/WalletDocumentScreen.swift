import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// One document: turn it around, copy what it says, send its scan.
struct WalletDocumentScreen: View {
    @Bindable var store: WalletStore
    let id: Int

    private struct Suggestion: Identifiable {
        let id = UUID()
        var fields: [WalletField: String] = [:]
    }

    @Environment(\.dismiss) private var dismiss
    @State private var editing: Suggestion?
    @State private var opened: URL?
    @State private var opening: Int?
    @State private var photos: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isPickingFile = false
    @State private var isScanning = false
    @State private var scan: WalletScan?
    @State private var isAskingWhere = false
    @State private var isConfirmingRemoval = false
    @State private var isUploading = false
    @State private var problem: String?

    var body: some View {
        if let document = store.document(id) {
            content(document)
        } else {
            ContentUnavailableView("Este documento ya no está", systemImage: "wallet.bifold")
        }
    }

    private func content(_ document: WalletDocument) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                WalletModel(document: document).frame(height: 300).padding(.horizontal, -16)
                if let expiry = document.expiry { validity(expiry) }
                if document.isEmpty { beginning } else {
                    details(document)
                    scans(document)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(document.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            let urls = document.files.compactMap { store.url(of: $0, in: document) }
            if !urls.isEmpty { ToolbarItem(placement: .topBarTrailing) { ShareLink(items: urls) { Label("Enviar escaneo", systemImage: "square.and.arrow.up") } } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Más", systemImage: "ellipsis") {
                    Button("Editar datos", systemImage: "pencil") { editing = Suggestion() }
                    Menu("Subir escaneo", systemImage: "doc.badge.plus") { sources }
                    Divider()
                    Button("Quitar de la wallet", systemImage: "trash", role: .destructive) { isConfirmingRemoval = true }
                }
            }
        }
        .refreshable { await store.refresh() }
        .sheet(item: $editing) { WalletEditor(store: store, document: document, suggested: $0.fields) }
        .quickLookPreview($opened)
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 6, selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) { _, chosen in
            guard !chosen.isEmpty else { return }
            photos = []
            prepare {
                var images: [UIImage] = []
                for item in chosen {
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw WalletScan.Failure.unreadable }
                    images.append(image)
                }
                return try await WalletScan.make(from: images)
            }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.pdf, .image]) { result in
            prepare {
                let url = try result.get()
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                return try await WalletScan.make(from: Data(contentsOf: url))
            }
        }
        .fullScreenCover(isPresented: $isScanning) { DocumentScanner { pages in prepare { try await WalletScan.make(from: pages) } }.ignoresSafeArea() }
        .confirmationDialog("Ya hay un escaneo", isPresented: $isAskingWhere, titleVisibility: .visible) {
            Button("Reemplazar") { Task { await upload(replacing: true) } }
            Button("Guardar los dos") { Task { await upload(replacing: false) } }
            Button("Cancelar", role: .cancel) { scan = nil }
        } message: { Text("Reemplázalo si renovaste el documento.") }
        .confirmationDialog("¿Quitar \(document.title.lowercasedFirst)?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Quitar", role: .destructive) { Task { await remove() } }
        } message: { Text("Se borran sus datos y sus escaneos para los dos.") }
        .problem("No se pudo", $problem)
        #if DEBUG
            .task {
                guard let path = ProcessInfo.processInfo.environment["WALLET_SCAN"], document.files.isEmpty else { return }
                prepare { try await WalletScan.make(from: Data(contentsOf: URL(filePath: path))) }
            }
        #endif
    }

    private func validity(_ expiry: WalletExpiry) -> some View {
        VStack(spacing: 2) {
            WalletExpiryLabel(expiry: expiry).font(.headline)
            Text(SavingsScreen.long(expiry.day)).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var beginning: some View {
        VStack(spacing: 14) {
            Text("Sube el escaneo y se llenan los datos que se alcancen a leer. La lectura se hace en tu iPhone.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Menu { sources } label: {
                HStack(spacing: 8) {
                    if isUploading { ProgressView().tint(.white) } else { Image(systemName: "doc.badge.plus") }
                    Text(isUploading ? "Subiendo" : "Subir escaneo")
                }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 38)
            }
            .buttonStyle(.glassProminent).disabled(isUploading)
            Button { editing = Suggestion() } label: { Text("Escribir los datos").font(.headline).frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.glass)
        }
        .card(padding: 20)
    }

    @ViewBuilder private var sources: some View {
        if DocumentScanner.isSupported { Button("Escanear con la cámara", systemImage: "doc.viewfinder") { isScanning = true } }
        Button("Elegir de Archivos", systemImage: "folder") { isPickingFile = true }
        Button("Elegir de Fotos", systemImage: "photo") { isPickingPhotos = true }
    }

    @ViewBuilder private func details(_ document: WalletDocument) -> some View {
        // Written in one of someone's documents, it is there in all of them.
        let birthDate = store.birthDate(of: document.holder)
        let fields = document.kind.fields.filter { document[$0] != nil || ($0 == .birthDate && birthDate != nil) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(fields) { field in
                WalletRow(label: field.label(on: document.kind), value: document[field] ?? birthDate ?? "", isDate: field.isDate, isCode: field.isCode)
                if field != fields.last || !document.extras.isEmpty { Divider() }
            }
            ForEach(Array(document.extras.enumerated()), id: \.offset) { index, extra in
                WalletRow(label: extra.label, value: extra.value, isDate: false, isCode: false)
                if index < document.extras.count - 1 { Divider() }
            }
            if fields.isEmpty, document.extras.isEmpty {
                Button("Escribir los datos", systemImage: "pencil") { editing = Suggestion() }.font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            }
        }
        .card(padding: 4).padding(.horizontal, 0)
    }

    private func scans(_ document: WalletDocument) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Escaneos").font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(document.files) { file in
                    Menu {
                        if let url = store.url(of: file, in: document) { ShareLink(item: url) { Label("Enviar", systemImage: "square.and.arrow.up") } }
                        Button("Borrar escaneo", systemImage: "trash", role: .destructive) { Task { await attempt { try await store.remove(file) } } }
                    } label: { WalletThumbnail(url: store.url(of: file, in: document), isBusy: opening == file.id) } primaryAction: { Task { await open(file, in: document) } }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Ver \(document.fileName(of: file))")
                }
                Menu { sources } label: {
                    VStack(spacing: 8) {
                        if isUploading { ProgressView() } else { Image(systemName: "plus").font(.title2.weight(.semibold)) }
                        Text(isUploading ? "Subiendo" : "Subir").font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: WalletThumbnail.height)
                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 16, style: .continuous))
                }
                .disabled(isUploading).accessibilityLabel("Subir escaneo")
            }
        }
        .card()
    }

    // MARK: Actions

    private func prepare(_ make: @escaping () async throws -> WalletScan) {
        Task {
            await attempt {
                scan = try await make()
                if store.document(id)?.files.isEmpty == false { isAskingWhere = true } else { await upload(replacing: false) }
            }
        }
    }

    private func upload(replacing: Bool) async {
        guard let scan, let document = store.document(id) else { return }
        self.scan = nil
        isUploading = true
        defer { isUploading = false }
        let reading = Task(priority: .utility) { await scan.read(as: document.kind) }
        await attempt {
            try await store.attach(scan, to: id, replacing: replacing)
            let found = await reading.value.filter { document[$0.key] != $0.value }
            if !found.isEmpty { editing = Suggestion(fields: found) }
        }
    }

    private func open(_ file: WalletDocument.File, in document: WalletDocument) async {
        opening = file.id
        defer { opening = nil }
        await attempt { opened = try await store.download(file, in: document) }
    }

    private func remove() async {
        await attempt {
            try await store.remove(id)
            dismiss()
        }
    }

    private func attempt(_ action: () async throws -> Void) async {
        do { try await action() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// A detail that copies itself when touched. Dates offer the other ways of
/// writing them.
private struct WalletRow: View {
    let label: String
    let value: String
    let isDate: Bool
    let isCode: Bool
    @State private var copies = 0
    @State private var isDone = false

    private var text: String { isDate ? WalletDate.dayFirst.text(Day(value)) : value }

    var body: some View {
        // Not a context menu: those keep the screen alive after it closes, and
        // its 3D scene stops the next one from being drawn.
        Group {
            if isDate {
                Menu {
                    WalletDateFormats(day: Day(value)) { copy($0) }
                } label: { row } primaryAction: { copy(text) }
            } else {
                Button { copy(text) } label: { row }
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(label), \(text)").accessibilityHint("Copia")
        .animation(.snappy, value: isDone)
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0 else { return }
            isDone = true
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { isDone = false }
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.footnote).foregroundStyle(.secondary)
                Text(text).font(isCode ? .system(.title3, design: .monospaced, weight: .medium) : .title3).multilineTextAlignment(.leading)
                    // A code broken in two gets a hyphen it doesn't have.
                    .lineLimit(isCode ? 1 : nil).minimumScaleFactor(isCode ? 0.5 : 1)
            }
            Spacer(minLength: 0)
            Text("Copiado").font(.footnote.weight(.semibold)).foregroundStyle(.green).opacity(isDone ? 1 : 0)
            Image(systemName: isDone ? "checkmark" : "doc.on.doc").foregroundStyle(isDone ? .green : .secondary).contentTransition(.symbolEffect(.replace)).frame(width: 24)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 56).contentShape(.rect)
    }

    private func copy(_ text: String) {
        WalletClipboard.copy(text)
        copies += 1
        AccessibilityNotification.Announcement("Copiado").post()
    }
}

private struct WalletThumbnail: View {
    static let height: CGFloat = 110
    let url: URL?
    let isBusy: Bool
    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.tertiarySystemFill)).frame(height: Self.height)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "doc.text").font(.title).foregroundStyle(.tertiary) }
            }
            .overlay { if isBusy { ProgressView().padding(12).background(.regularMaterial, in: .circle) } }
            .clipShape(.rect(cornerRadius: 16, style: .continuous)).contentShape(.rect)
            .task(id: url) { if let url { image = await WalletScan.thumbnail(of: url, side: 200) } else { image = nil } }
    }
}
