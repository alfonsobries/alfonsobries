import CoreImage.CIFilterBuiltins
import PDFKit
import SwiftUI

/// Sticker sheets for the boxes: letter paper, labels packed in rows and never
/// split between pages, drawn as vectors so the codes stay sharp.
nonisolated struct LabelSheet {
    enum Size: String, CaseIterable, Sendable {
        case large, small
        var name: String { self == .large ? "Grande" : "Chica" }
        var scale: CGFloat { self == .large ? 1 : 0.68 }
    }

    struct Label: Sendable { let name: String; let emoji: String; let location: String?; let url: URL }

    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let cm: CGFloat = 72 / 2.54
    private static let gap = 0.4 * cm

    static func cell(_ size: Size) -> CGSize { .init(width: 8 * cm * size.scale, height: 10.5 * cm * size.scale) }

    static func grid(_ size: Size) -> (columns: Int, rows: Int) {
        let area = page.insetBy(dx: cm, dy: cm), cell = cell(size)
        return (Int((area.width + gap) / (cell.width + gap)), Int((area.height + gap) / (cell.height + gap)))
    }

    static func pdf(_ labels: [Label], size: Size, cutLines: Bool) -> Data {
        let (columns, rows) = grid(size), cell = cell(size)
        let width = CGFloat(columns) * (cell.width + gap) - gap

        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for (index, label) in labels.enumerated() {
                let slot = index % (columns * rows)
                if slot == 0 { context.beginPage() }
                let origin = CGPoint(x: (page.width - width) / 2 + CGFloat(slot % columns) * (cell.width + gap), y: cm + CGFloat(slot / columns) * (cell.height + gap))
                draw(label, in: CGRect(origin: origin, size: cell), scale: size.scale, cutLines: cutLines, context.cgContext)
            }
        }
    }

    private static func draw(_ label: Label, in frame: CGRect, scale: CGFloat, cutLines: Bool, _ context: CGContext) {
        if cutLines {
            let path = UIBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 0.5 * cm * scale)
            path.setLineDash([4, 3], count: 2, phase: 0)
            UIColor(white: 0.65, alpha: 1).setStroke()
            path.stroke()
        }

        let content = frame.insetBy(dx: 0.55 * cm * scale, dy: 0.5 * cm * scale)
        var y = content.minY
        func write(_ text: String, size: CGFloat, weight: UIFont.Weight, color: UIColor, lines: CGFloat) {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byWordWrapping
            let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            let needed = string.boundingRect(with: .init(width: content.width, height: font.lineHeight * lines + 1), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil).height
            string.draw(with: .init(x: content.minX, y: y, width: content.width, height: ceil(min(needed, font.lineHeight * lines + 1))), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            y += ceil(needed)
        }

        write("\(label.emoji) \(label.name)", size: 0.6 * cm * scale, weight: .heavy, color: .black, lines: 2)
        if let location = label.location { y += 2; write(location, size: 0.36 * cm * scale, weight: .medium, color: .darkGray, lines: 1) }

        let hint = 0.3 * cm * max(scale, 0.8)
        let side = 5.8 * cm * scale
        drawCode(label.url, in: .init(x: frame.midX - side / 2, y: content.maxY - hint * 1.9 - side, width: side, height: side), context)
        y = content.maxY - hint * 1.3
        write("Escanea para ver qué hay dentro", size: hint, weight: .medium, color: .darkGray, lines: 1)
    }

    private static func drawCode(_ url: URL, in frame: CGRect, _ context: CGContext) {
        guard let modules = modules(url) else { return }
        let unit = frame.width / CGFloat(modules.count)
        context.setFillColor(UIColor.black.cgColor)
        for (row, line) in modules.enumerated() {
            for (column, isDark) in line.enumerated() where isDark {
                // A hair of overlap, or printers show seams between squares.
                context.fill(.init(x: frame.minX + CGFloat(column) * unit, y: frame.minY + CGFloat(row) * unit, width: unit + 0.1, height: unit + 0.1))
            }
        }
    }

    /// The code as rows of dark and light squares, without its quiet margin.
    static func modules(_ url: URL) -> [[Bool]]? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "Q"
        guard let image = filter.outputImage else { return nil }
        let side = Int(image.extent.width)
        var pixels = [UInt8](repeating: 0, count: side * side)
        CIContext().render(image, toBitmap: &pixels, rowBytes: side, bounds: image.extent, format: .R8, colorSpace: nil)
        let rows = (0 ..< side).map { row in (0 ..< side).map { pixels[row * side + $0] < 128 } }
        let dark = rows.indices.filter { rows[$0].contains(true) }
        guard let first = dark.first, let last = dark.last else { return nil }
        return rows[first ... last].map { Array($0[first ... last]) }
    }
}

struct LabelsSheet: View {
    let store: BoxStore
    @State var selected: Set<String>
    @AppStorage("labels.size") private var size = LabelSheet.Size.large
    @AppStorage("labels.cutLines") private var cutLines = true
    @State private var pdf: Data?
    @Environment(\.dismiss) private var dismiss

    private struct Request: Equatable { let selected: Set<String>; let size: LabelSheet.Size; let cutLines: Bool }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    if selected.isEmpty { ContentUnavailableView("Elige al menos una caja", systemImage: "shippingbox") }
                    else if let pdf { PDFPreview(data: pdf).accessibilityLabel("Vista previa de las etiquetas") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground))

                VStack(spacing: 16) {
                    if store.boxes.count > 1 {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(store.boxes) { box in
                                    let isOn = selected.contains(box.token)
                                    Button { if isOn { selected.remove(box.token) } else { selected.insert(box.token) } } label: {
                                        Text("\(box.emoji) \(box.name)").font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 38)
                                            .background(isOn ? Color.orange.opacity(0.2) : Color(.tertiarySystemFill), in: .capsule).overlay { Capsule().strokeBorder(.orange, lineWidth: isOn ? 1.5 : 0) }
                                    }
                                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .scrollIndicators(.hidden)
                    }
                    VStack(spacing: 14) {
                        Picker("Tamaño", selection: $size) { ForEach(LabelSheet.Size.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                        Toggle("Líneas para recortar", isOn: $cutLines)
                        Button(action: printSheet) { Label("Imprimir", systemImage: "printer").font(.headline).frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.glassProminent).disabled(pdf == nil || selected.isEmpty)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 16)
            }
            .navigationTitle("Etiquetas").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { if let file { ShareLink(item: file) } }
            }
        }
        .tint(.orange)
        .task(id: Request(selected: selected, size: size, cutLines: cutLines)) {
            let labels = store.boxes.filter { selected.contains($0.token) }.map { LabelSheet.Label(name: $0.name, emoji: $0.emoji, location: $0.location, url: $0.publicUrl) }
            pdf = labels.isEmpty ? nil : LabelSheet.pdf(labels, size: size, cutLines: cutLines)
        }
    }

    private var file: URL? {
        guard let pdf else { return nil }
        let url = URL.temporaryDirectory.appending(path: "Etiquetas.pdf")
        return (try? pdf.write(to: url)) == nil ? nil : url
    }

    private func printSheet() {
        guard let pdf else { return }
        let printer = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = "Etiquetas de cajas"
        info.outputType = .general
        printer.printInfo = info
        printer.printingItem = pdf
        printer.present(animated: true)
    }
}

private struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context _: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        view.pageBreakMargins = .init(top: 12, left: 12, bottom: 12, right: 12)
        return view
    }

    func updateUIView(_ view: PDFView, context _: Context) {
        guard view.document?.dataRepresentation() != data else { return }
        view.document = PDFDocument(data: data)
        view.autoScales = true
    }
}
