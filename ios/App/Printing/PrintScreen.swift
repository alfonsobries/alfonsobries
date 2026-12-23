import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// Pick what to print. The printer says here whether it is ready.
struct PrintScreen: View {
    private struct Pending: Identifiable {
        let id = UUID()
        let load: () async throws -> [PrintItem]
    }

    @State private var finder = PrinterFinder()
    @State private var pending: Pending?
    @State private var photos: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isPickingFiles = false
    @State private var isScanning = false
    @State private var scanned: [UIImage] = []
    @State private var problem: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    PrinterLine(finder: finder)
                    source("Fotos", "Elige una o varias", "photo.on.rectangle.angled", .blue) { isPickingPhotos = true }
                    source("Archivos", "PDF, Word, Excel y más", "folder.fill", .orange) { isPickingFiles = true }
                    if VNDocumentCameraViewController.isSupported {
                        source("Fotocopiar", "Tómale foto a un papel", "doc.viewfinder.fill", .green) { isScanning = true }
                    }
                    tip
                    if finder.state == .ready, !finder.status.inks.isEmpty { InkCard(inks: finder.status.inks) }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Imprimir")
            .toolbar { CloseAppButton() }
        }
        .task(id: phase) { if phase == .active { await finder.run() } }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 20, matching: .images)
        .onChange(of: photos) { _, chosen in
            guard !chosen.isEmpty else { return }
            photos = []
            open {
                var urls: [URL] = []
                for item in chosen {
                    guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                    urls.append(try PrintFiles.keep(data, item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"))
                }
                return try await PrintLoader.load(urls)
            }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.image, .pdf, .content], allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls):
                open {
                    try await PrintLoader.load(urls.map { url in
                        let isOpen = url.startAccessingSecurityScopedResource()
                        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                        return try PrintFiles.keep(url)
                    })
                }
            case let .failure(error): problem = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $isScanning, onDismiss: openScan) { DocumentScanner { scanned = $0 }.ignoresSafeArea() }
        .fullScreenCover(item: $pending) { pending in PrintFlow(load: pending.load, finder: finder) { self.pending = nil } }
        .problem("No se pudo abrir", $problem)
        #if DEBUG
            .task {
                guard let paths = ProcessInfo.processInfo.environment["PRINT_FILES"] else { return }
                open { try await PrintLoader.load(paths.split(separator: "|").map { $0.hasPrefix("http") ? URL(string: String($0))! : URL(filePath: String($0)) }) }
            }
        #endif
    }

    private func open(_ load: @escaping () async throws -> [PrintItem]) {
        PrintFiles.clean()
        pending = Pending(load: load)
    }

    private func openScan() {
        guard !scanned.isEmpty else { return }
        let pages = scanned
        scanned = []
        open {
            var items: [PrintItem] = []
            for page in pages {
                guard let data = page.jpegData(compressionQuality: 0.9) else { continue }
                if let item = await PrintLoader.photo(try PrintFiles.keep(data, "jpg"), isPhoto: false) { items.append(item) }
            }
            return items
        }
    }

    private func source(_ name: String, _ detail: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundStyle(.white).frame(width: 56, height: 56).background(color.gradient, in: .rect(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.title3.weight(.semibold))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private var tip: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.and.arrow.up").font(.title3).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text("También sin abrir la app").font(.subheadline.weight(.semibold))
                Text("En Fotos, WhatsApp o cualquier documento, toca Compartir y elige Alfonso. Si no lo ves, desliza los íconos y toca Más.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

private struct InkCard: View {
    let inks: [PrinterStatus.Ink]

    private static let colors: [String: Color] = ["Negro": .black, "Gris": .gray, "Rojo": .red, "Azul": .cyan, "Rosa": .pink, "Amarillo": .yellow]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tinta").font(.headline)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(inks) { ink in
                    VStack(spacing: 6) {
                        Capsule().fill(.quaternary).frame(width: 14, height: 56)
                            .overlay(alignment: .bottom) { Capsule().fill(Self.colors[ink.name] ?? .gray).strokeBorder(.gray.opacity(0.4), lineWidth: 0.5).frame(height: max(14, 56 * CGFloat(ink.level) / 100)) }
                        Text(ink.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ink.name)
                    .accessibilityValue("\(ink.level) por ciento")
                }
            }
            Text("Es lo que calcula la impresora. Para estar seguro, mira los tanques.").font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }
}

private struct DocumentScanner: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onScan((0 ..< scan.pageCount).map(scan.imageOfPage))
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_: VNDocumentCameraViewController) { parent.dismiss() }
        func documentCameraViewController(_: VNDocumentCameraViewController, didFailWithError _: Error) { parent.dismiss() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_: VNDocumentCameraViewController, context _: Context) {}
}
