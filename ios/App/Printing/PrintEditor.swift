import SwiftUI

/// See the sheet, touch Imprimir. Everything else is optional.
struct PrintEditor: View {
    @Bindable var session: PrintSession
    let finder: PrinterFinder
    let close: () -> Void

    @State private var isCropping = false
    @State private var isShowingOptions = false
    @State private var isShowingMeasures = false
    @ScaledMetric private var sheetHeight = 300

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .editing: editor
                default: PrintProgress(session: session, finder: finder, close: close)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Imprimir")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                if session.phase == .editing { ToolbarItem(placement: .cancellationAction) { Button("Cancelar", action: close) } }
            }
        }
        .animation(.smooth, value: session.phase == .editing)
        .onChange(of: finder.status.paper, initial: true) { _, paper in session.loadedPaper = paper }
        .onChange(of: finder.kind, initial: true) { _, kind in session.kind = kind }
        .onChange(of: session.pages) { _, pages in if !pages.contains(session.selection + 1) { session.selection = pages.lowerBound - 1 } }
        .sheet(isPresented: $isCropping) { CropView(session: session, index: session.selection) }
        .sheet(isPresented: $isShowingOptions) { PrintOptions(session: session).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $isShowingMeasures) { MeasureSheet(session: session).presentationDetents([.medium]) }
        .sensoryFeedback(.selection, trigger: session.size)
        .sensoryFeedback(.selection, trigger: session.isColor)
        .sensoryFeedback(.selection, trigger: session.isTogether)
    }

    private var editor: some View {
        ScrollView {
            VStack(spacing: 18) {
                SheetPager(session: session).frame(height: sheetHeight.clamped(to: 300 ... 380))
                PrinterPicker(finder: finder).padding(.horizontal, 20)
                if session.canShareSheet { arrangement }
                tools
                sizes
                color
                copies
                options
            }
            .padding(.vertical, 12)
            .animation(.snappy, value: session.canShareSheet)
        }
        .safeAreaInset(edge: .bottom) { PrintBar(session: session, finder: finder) }
    }

    private var tools: some View {
        HStack(spacing: 12) {
            tool("Recortar", "crop") { isCropping = true }
            tool("Girar", "rotate.right") { withAnimation(.snappy) { session.turn(session.selection) } }
        }
        .padding(.horizontal, 20)
    }

    private func tool(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 48)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16)).contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private var sizes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tamaño").font(.headline).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            if session.paper.isPhoto {
                Text("Llena todo el papel de foto.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(PrintSize.presets) { size in
                            SizeCard(size: size, paper: session.paper, isSelected: session.size == size) { withAnimation(.snappy) { session.size = size } }
                        }
                        SizeCard(size: isCustom ? session.size : .custom(width: 8, height: 8), paper: session.paper, isSelected: isCustom, showsDetail: isCustom) {
                            if !isCustom { withAnimation(.snappy) { session.size = .custom(width: 8, height: 8) } }
                            isShowingMeasures = true
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isCustom: Bool { if case .custom = session.size { true } else { false } }

    private var color: some View {
        Picker("Color", selection: $session.isColor) {
            Text("A color").tag(true)
            Text("Blanco y negro").tag(false)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .padding(.horizontal, 20)
    }

    private var copies: some View {
        VStack(spacing: 12) {
            Stepper(value: $session.copies, in: 1 ... PrintSession.maximumCopies) {
                Text(session.copies == 1 ? "1 copia" : "\(session.copies) copias").font(.body.weight(.medium)).monospacedDigit()
            }
        }
        .card()
        .padding(.horizontal, 20)
    }

    private var arrangement: some View {
        Picker("Acomodo", selection: $session.isTogether.animation(.snappy)) {
            Text("Una por hoja").tag(false)
            Text("Las que quepan").tag(true)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .padding(.horizontal, 20)
    }

    private var options: some View {
        Button { isShowingOptions = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Más opciones").font(.body.weight(.medium))
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 20)
    }

    private var summary: String {
        var parts = ["Calidad \(session.quality.name.lowercased())", "papel \(session.paper.name.lowercased())"]
        if session.included.count < session.items.count { parts.append("páginas \(session.pages.lowerBound) a \(session.pages.upperBound)") }
        return parts.joined(separator: ", ")
    }
}

nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The sheets as they will come out, side by side.
private struct SheetPager: View {
    let session: PrintSession
    @State private var position: Int?

    var body: some View {
        let layout = session.layout
        GeometryReader { space in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(layout.sheets.indices, id: \.self) { index in
                        SheetView(session: session, sheet: layout.sheets[index]).padding(.horizontal, 28).padding(.vertical, 6)
                            .frame(width: space.size.width, height: space.size.height)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .scrollDisabled(layout.sheets.count < 2)
        }
        .overlay(alignment: .bottom) {
            if layout.sheets.count > 1 {
                Text("Hoja \((position ?? 0).clamped(to: 0 ... layout.sheets.count - 1) + 1) de \(layout.sheets.count)")
                    .font(.footnote.weight(.semibold)).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 6).glassEffect()
            }
        }
        .onChange(of: position) { _, index in
            guard let index, layout.sheets.indices.contains(index), let first = layout.sheets[index].placements.first else { return }
            let items = layout.sheets[index].placements.map { session.included[$0.item] }
            if !items.contains(session.selection) { session.selection = session.included[first.item] }
        }
    }
}

private struct SheetView: View {
    let session: PrintSession
    let sheet: PrintLayout.Sheet
    @State private var start: CGSize?

    /// Alone on a sheet with room around it, a photo goes wherever one drags it.
    private var isMovable: Bool { session.size != .sheet && !session.paper.isPhoto && session.layout.sheets.count == 1 && sheet.placements.count == 1 }
    private var hasChoices: Bool { Set(sheet.placements.map(\.item)).count > 1 }

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width / sheet.size.width, space.size.height / sheet.size.height)
            let size = CGSize(width: sheet.size.width * scale, height: sheet.size.height * scale)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.withCGContext { cg in
                        cg.scaleBy(x: scale, y: scale)
                        session.paint(sheet, cg) { .init(image: session.items[$0].preview) }
                    }
                }
                .grayscale(session.isColor ? 0 : 1)
                if hasChoices { choices(scale) }
            }
            .frame(width: size.width, height: size.height)
            .background(.white)
            .clipShape(.rect(cornerRadius: 3))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .frame(width: space.size.width, height: space.size.height)
            .gesture(drag(scale), isEnabled: isMovable)
        }
        .accessibilityElement(children: hasChoices ? .contain : .ignore)
        .accessibilityLabel("Vista previa de la hoja")
        .accessibilityValue("\(session.size.name), \(session.size.detail)")
    }

    private func choices(_ scale: CGFloat) -> some View {
        ForEach(sheet.placements.indices, id: \.self) { index in
            let placement = sheet.placements[index], item = session.included[placement.item]
            Button { session.selection = item } label: {
                Rectangle().fill(.clear).contentShape(.rect)
                    .overlay { if session.selection == item { Rectangle().strokeBorder(.tint, lineWidth: 3) } }
            }
            .buttonStyle(.plain)
            .frame(width: placement.frame.width * scale, height: placement.frame.height * scale)
            .offset(x: placement.frame.minX * scale, y: placement.frame.minY * scale)
            .accessibilityLabel("Foto \(item + 1)")
            .accessibilityAddTraits(session.selection == item ? .isSelected : [])
        }
    }

    private func drag(_ scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let from = start ?? session.offset
                start = from
                let frame = sheet.placements[0].frame, inset = session.paper.inset
                let room = CGSize(width: max(0, (sheet.size.width - frame.width) / 2 - inset), height: max(0, (sheet.size.height - frame.height) / 2 - inset))
                var next = CGSize(width: (from.width + value.translation.width / scale).clamped(to: -room.width ... room.width), height: (from.height + value.translation.height / scale).clamped(to: -room.height ... room.height))
                if abs(next.width) < 8 { next.width = 0 }
                if abs(next.height) < 8 { next.height = 0 }
                session.offset = next
            }
            .onEnded { _ in start = nil }
    }
}

/// A sheet in miniature with the space the photo takes.
private struct SizeCard: View {
    let size: PrintSize
    let paper: Paper
    let isSelected: Bool
    var showsDetail = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                let height: CGFloat = 46, scale = height / paper.size.height
                let frame = size.points ?? CGSize(width: paper.size.width - 60, height: paper.size.height - 60)
                RoundedRectangle(cornerRadius: 2).fill(.white).strokeBorder(.gray.opacity(0.45), lineWidth: 1)
                    .frame(width: paper.size.width * scale, height: height)
                    .overlay { RoundedRectangle(cornerRadius: 1).fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.gray.opacity(0.55))).frame(width: frame.width * scale, height: frame.height * scale) }
                Text(size.name).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(showsDetail ? size.detail : "Tú eliges").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 76)
            .padding(.horizontal, 10).padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, lineWidth: 2.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The printer's state in one line, and the button.
private struct PrintBar: View {
    let session: PrintSession
    let finder: PrinterFinder

    private var isReady: Bool { finder.state == .ready && finder.status.need == nil && !finder.status.isBusy }

    var body: some View {
        VStack(spacing: 10) {
            if !isReady { PrinterLine(finder: finder) }
            Button { if let printer = finder.printer { session.print(on: printer) } } label: {
                VStack(spacing: 0) {
                    Label("Imprimir", systemImage: "printer.fill").font(.title3.weight(.semibold))
                    Text(session.sheetCount == 1 ? "1 hoja" : "\(session.sheetCount) hojas").font(.footnote).opacity(0.85).contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.glassProminent)
            .disabled(!isReady)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .background { Color(.systemGroupedBackground).ignoresSafeArea().shadow(color: .black.opacity(0.08), radius: 8, y: -2) }
        .animation(.snappy, value: isReady)
    }
}

struct PrinterPicker: View {
    @Bindable var finder: PrinterFinder

    var body: some View {
        Picker("Impresora", selection: $finder.kind) { ForEach(PrinterKind.allCases) { Text($0.name).tag($0) } }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .sensoryFeedback(.selection, trigger: finder.kind)
    }
}

/// What the printer needs, in words anyone can act on.
struct PrinterLine: View {
    let finder: PrinterFinder

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if finder.state == .searching { ProgressView() } else { Image(systemName: icon).foregroundStyle(color) }
            Text(message).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var isFine: Bool { finder.state == .ready && finder.status.need == nil && !finder.status.isBusy }
    private var color: Color { isFine ? .green : .orange }

    private var icon: String {
        switch finder.state {
        case .searching: "magnifyingglass"
        case .noWifi: "wifi.slash"
        case .denied: "lock.fill"
        case .missing: "power"
        case .ready: finder.status.need != nil ? "exclamationmark.triangle.fill" : finder.status.isBusy ? "hourglass" : "checkmark.circle.fill"
        }
    }

    private var message: String {
        switch finder.state {
        case .searching: "Buscando la \(finder.kind.name)"
        case .noWifi: "Conéctate al wifi de la casa."
        case .denied: "Falta un permiso: abre Ajustes, entra a Apps, luego a Alfonso, y prende Red local."
        case .missing: "Prende la \(finder.kind.name). En cuanto esté lista, aquí aparece."
        case .ready: finder.status.need ?? (finder.status.isBusy ? "Está imprimiendo otra cosa. Espera un momento." : "\(finder.kind.name) lista")
        }
    }
}

private struct PrintOptions: View {
    @Bindable var session: PrintSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Calidad", selection: Binding { session.quality } set: { session.chosenQuality = $0 }) {
                        ForEach(session.kind.qualities) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Calidad")
                } footer: {
                    Text(session.kind.qualities.contains(.draft) ? "Borrador es más rápida y gasta menos tinta. Alta es para fotos que vas a guardar." : "Normal gasta menos tinta. Alta es para fotos que vas a guardar.")
                }
                Section {
                    Picker("Papel", selection: Binding { session.paper } set: { session.chosenPaper = $0 }) {
                        ForEach(Paper.allCases) { Text($0.name).tag($0) }
                    }
                } footer: {
                    Text("Elige el papel que está puesto en la impresora. En papel de foto sale sin bordes.")
                }
                if session.items.count > 1 {
                    Section(session.isDocument ? "Páginas" : "Fotos") {
                        Stepper("Desde la \(session.pages.lowerBound)", value: Binding { session.pages.lowerBound } set: { session.pages = $0 ... max($0, session.pages.upperBound) }, in: 1 ... session.items.count)
                        Stepper("Hasta la \(session.pages.upperBound)", value: Binding { session.pages.upperBound } set: { session.pages = min($0, session.pages.lowerBound) ... $0 }, in: 1 ... session.items.count)
                    }
                    .monospacedDigit()
                }
            }
            .navigationTitle("Más opciones")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }
}

private struct MeasureSheet: View {
    @Bindable var session: PrintSession
    @Environment(\.dismiss) private var dismiss

    private var measures: CGSize { session.size.centimeters ?? CGSize(width: 8, height: 8) }
    private var limits: CGSize {
        let size = session.paper.size, inset = session.paper.inset * 2
        return CGSize(width: ((size.width - inset) / .pointsPerCentimeter * 2).rounded(.down) / 2, height: ((size.height - inset) / .pointsPerCentimeter * 2).rounded(.down) / 2)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Ancho", measures.width, limits.width) { session.size = .custom(width: $0, height: measures.height) }
                    row("Alto", measures.height, limits.height) { session.size = .custom(width: measures.width, height: $0) }
                } footer: {
                    Text("Si la foto está acostada, las medidas se voltean solas.")
                }
            }
            .navigationTitle("A tu medida")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }

    private func row(_ name: String, _ value: CGFloat, _ limit: CGFloat, set: @escaping (CGFloat) -> Void) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(name) { Text("\(PrintSize.text(value)) cm").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(.primary) }
            Slider(value: Binding { value } set: { set($0) }, in: 2 ... limit, step: 0.5) { Text(name) }.accessibilityValue("\(PrintSize.text(value)) centímetros")
        }
    }
}

/// From the button to the sheet in one's hand.
private struct PrintProgress: View {
    let session: PrintSession
    let finder: PrinterFinder
    let close: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            symbol.font(.system(size: 72)).frame(height: 96)
            VStack(spacing: 8) {
                Text(title).font(.title.bold())
                Text(detail).font(.body).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            if case let .sending(progress) = session.phase { ProgressView(value: progress).frame(maxWidth: 240) }
            Spacer()
            buttons
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth, value: title)
        .sensoryFeedback(trigger: title) { _, _ in
            switch session.phase {
            case .done: .success
            case .failed: .error
            default: nil
            }
        }
    }

    /// Paper that runs out halfway still needs somebody.
    private var need: String? { session.phase == .printing || isSending ? finder.status.need : nil }
    private var isSending: Bool { if case .sending = session.phase { true } else { false } }

    @ViewBuilder private var symbol: some View {
        switch session.phase {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).transition(.scale.combined(with: .opacity))
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        default: Image(systemName: need == nil ? "printer.fill" : "exclamationmark.triangle.fill").foregroundStyle(need == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange)).symbolEffect(.pulse)
        }
    }

    private var title: String {
        if need != nil { return "La impresora te necesita" }
        return switch session.phase {
        case .done: "¡Listo!"
        case .failed: "No se imprimió"
        case .printing: "Imprimiendo"
        case .sending: "Enviando"
        default: "Preparando"
        }
    }

    private var detail: String {
        if let need { return need }
        return switch session.phase {
        case .done: session.sheetCount == 1 ? "Recoge tu hoja en la impresora." : "Recoge tus hojas en la impresora."
        case let .failed(message): message
        case .printing: "Ya está en la impresora. Puedes cerrar."
        default: "No cierres esta pantalla todavía."
        }
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            switch session.phase {
            case .done:
                big("Terminar", action: close)
                Button("Imprimir otra vez") { session.edit() }.controlSize(.large)
            case .failed:
                big("Volver a intentar") { session.edit() }
                Button("Cerrar", action: close).controlSize(.large)
            case .printing:
                big("Cerrar", action: close)
                Button("Cancelar impresión", role: .destructive) { session.cancel() }.controlSize(.large)
            default:
                Button("Cancelar impresión", role: .destructive) { session.cancel() }.controlSize(.large)
            }
        }
    }

    private func big(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(name).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.glassProminent)
    }
}
