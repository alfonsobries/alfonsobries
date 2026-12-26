import SwiftUI

/// Put the sheet on the glass, touch Escanear. The pages pile up until one
/// sends them, prints them or starts over.
struct ScanScreen: View {
    @Bindable var store: ScanStore

    private struct Shared: Identifiable { let id = UUID(); let files: [URL] }
    private struct Copy: Identifiable { let id = UUID(); let files: [URL] }

    @State private var finder = PrinterFinder(.epson)
    @State private var copyFinder = PrinterFinder()
    @State private var shared: Shared?
    @State private var copy: Copy?
    @State private var isPreparing = false
    @State private var isClearing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.isScanning {
                        ScanningSheet(image: store.arriving, ratio: CGFloat(store.settings.width) / CGFloat(store.settings.height))
                    } else if let index = store.selected {
                        ScannedPages(store: store)
                        tools(index)
                    } else {
                        instructions
                    }
                    if !store.isScanning { options }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Escanear")
            .toolbarTitleDisplayMode(store.pages.isEmpty && !store.isScanning ? .automatic : .inline)
            .toolbar {
                CloseAppButton()
                if !store.pages.isEmpty, !store.isScanning { ToolbarItem(placement: .topBarTrailing) { Button("Empezar de nuevo", systemImage: "trash", role: .destructive) { isClearing = true } } }
            }
            .safeAreaInset(edge: .bottom) { bar }
        }
        .animation(.smooth, value: store.isScanning)
        .animation(.snappy, value: store.pages.map(\.id))
        .task(id: phase) { if phase == .active { await finder.run() } }
        .task(id: copy?.id) { if copy != nil { await copyFinder.run() } }
        .confirmationDialog("¿Borrar todo y empezar de nuevo?", isPresented: $isClearing, titleVisibility: .visible) { Button("Borrar", role: .destructive) { store.clear() } }
        .sheet(item: $shared) { ShareSheet(files: $0.files).presentationDetents([.medium, .large]) }
        .fullScreenCover(item: $copy) { copy in
            PrintFlow(load: { try await load(copy.files) }, finder: copyFinder) { self.copy = nil }.tint(.indigo)
        }
        .problem("No se pudo terminar", $store.problem)
        .sensoryFeedback(trigger: store.pages.count) { old, new in new > old ? .success : nil }
    }

    private var instructions: some View {
        VStack(spacing: 14) {
            Image(.iconEscanear).resizable().scaledToFit().frame(width: 132, height: 132).clipShape(.rect(cornerRadius: 31, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 12, y: 6).accessibilityHidden(true)
            Text("Pon la hoja boca abajo en el cristal").font(.title3.weight(.semibold))
            Text("Baja la tapa y toca Escanear. Puedes juntar varias hojas en un solo PDF.").font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Color", selection: $store.settings.isColor) {
                Text("A color").tag(true)
                Text("Blanco y negro").tag(false)
            }
            Picker("Calidad", selection: $store.settings.detail) { ForEach(ScanSettings.Detail.allCases) { Text($0.name).tag($0) } }
            Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .card()
        .sensoryFeedback(.selection, trigger: store.settings)
    }

    private var detail: String {
        switch store.settings.detail {
        case .quick: "Pesa poco. Para mandar algo rápido."
        case .normal: "Para casi todo: recibos, papeles y trámites."
        case .fine: "Para fotos y letra muy chica. Tarda y pesa más."
        }
    }

    private func tools(_ index: Int) -> some View {
        HStack(spacing: 12) {
            if store.pages[index].cropped != nil {
                tool(store.pages[index].isCropped ? "Hoja entera" : "Recortar", store.pages[index].isCropped ? "arrow.up.left.and.arrow.down.right" : "crop") { withAnimation(.snappy) { store.pages[index].isCropped.toggle() } }
            }
            tool("Girar", "rotate.right") { withAnimation(.snappy) { store.turn(index) } }
            tool("Borrar", "trash") { withAnimation(.snappy) { store.remove(index) } }
        }
    }

    private func tool(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.body.weight(.medium)).frame(height: 22)
                Text(name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16)).contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private var isReady: Bool { finder.state == .ready }

    private var bar: some View {
        VStack(spacing: 10) {
            if store.isScanning {
                Button(role: .cancel) { store.cancel() } label: { Text("Cancelar").font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.glass)
            } else {
                // A printer out of paper scans just the same.
                if !isReady { PrinterLine(finder: finder) }
                if store.pages.isEmpty { scanButton("Escanear", "scanner.fill").buttonStyle(.glassProminent) } else {
                    scanButton("Escanear otra hoja", "plus").buttonStyle(.glass)
                    HStack(spacing: 10) {
                        Menu {
                            Button("Como PDF", systemImage: "doc.richtext") { prepare { shared = Shared(files: [try await store.pdf()]) } }
                            Button(store.pages.count == 1 ? "Como imagen" : "Como imágenes", systemImage: "photo") { prepare { shared = Shared(files: try await store.images()) } }
                        } label: { Label("Enviar", systemImage: "square.and.arrow.up").font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.glassProminent)
                        Button { prepare { copyFinder.kind = .canon; copy = Copy(files: try await store.images()) } } label: { Label("Imprimir", systemImage: "printer.fill").font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }
                            .buttonStyle(.glassProminent)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .disabled(isPreparing)
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .background { Color(.systemGroupedBackground).ignoresSafeArea().shadow(color: .black.opacity(0.08), radius: 8, y: -2) }
        .animation(.snappy, value: isReady)
    }

    private func scanButton(_ name: String, _ icon: String) -> some View {
        Button { if let printer = finder.printer { store.scan(on: printer) } } label: { Label(name, systemImage: icon).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }.disabled(!isReady)
    }

    private func prepare(_ work: @escaping () async throws -> Void) {
        isPreparing = true
        Task {
            do { try await work() } catch { store.problem = (error as? LocalizedError)?.errorDescription ?? "Vuelve a intentar." }
            isPreparing = false
        }
    }

    private func load(_ files: [URL]) async throws -> [PrintItem] {
        var items: [PrintItem] = []
        for file in files { if let item = await PrintLoader.photo(file, isPhoto: false) { items.append(item) } }
        guard !items.isEmpty else { throw PrintLoader.Failure.empty }
        return items
    }
}

/// The sheet as it comes in, with the light of the scanner over it.
private struct ScanningSheet: View {
    let image: UIImage?
    let ratio: CGFloat
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        VStack(spacing: 16) {
            Color(.secondarySystemGroupedBackground)
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } }
                .overlay { if !isStill { beam } }
                .aspectRatio(ratio, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.62 }
            HStack(spacing: 10) {
                ProgressView()
                Text(image == nil ? "Preparando el escáner" : "Escaneando. No levantes la tapa.").font(.headline)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var beam: some View {
        TimelineView(.animation) { time in
            GeometryReader { space in
                let cycle = time.date.timeIntervalSinceReferenceDate / 2.6, place = (1 - cos(cycle * 2 * .pi)) / 2
                LinearGradient(colors: [.clear, .teal.opacity(0.55), .white.opacity(0.9), .teal.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 70).offset(y: place * space.size.height - 35)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ScannedPages: View {
    @Bindable var store: ScanStore

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(store.pages.enumerated()), id: \.element.id) { index, page in
                        picture(page).padding(.horizontal, 14).padding(.vertical, 10).containerRelativeFrame(.horizontal)
                            .accessibilityElement().accessibilityLabel("Hoja \(index + 1) de \(store.pages.count)").accessibilityAddTraits(.isImage)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $store.selection)
            .scrollIndicators(.hidden)
            .containerRelativeFrame(.vertical) { height, _ in max(220, height * 0.46) }
            if store.pages.count > 1, let index = store.selected { Text("Hoja \(index + 1) de \(store.pages.count)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary) }
        }
    }

    private func picture(_ page: ScannedPage) -> some View {
        GeometryReader { space in
            let isTurned = page.turns % 2 != 0
            let size = isTurned ? space.size.turned : space.size
            Image(uiImage: page.preview).resizable().scaledToFit()
                .clipShape(.rect(cornerRadius: 3)).shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                .frame(width: size.width, height: size.height)
                .rotationEffect(.degrees(Double(page.turns) * 90))
                .frame(width: space.size.width, height: space.size.height)
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]

    func makeUIViewController(context _: Context) -> UIActivityViewController { UIActivityViewController(activityItems: files, applicationActivities: nil) }
    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
