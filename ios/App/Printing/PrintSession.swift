import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One print, from opening the file to picking up the sheet.
@Observable final class PrintSession {
    enum Phase: Equatable { case editing, preparing, sending(Double), printing, done, failed(String) }

    let items: [PrintItem]
    private(set) var adjustments: [Adjustment]
    private(set) var phase = Phase.editing

    var size: PrintSize { didSet { if size != oldValue { fitCrops() } } }
    /// The sheet the printer says it has, until someone picks another.
    var loadedPaper: Paper? { didSet { if chosenPaper == nil, loadedPaper != oldValue { fitCrops() } } }
    var chosenPaper: Paper? { didSet { fitCrops() } }
    var chosenQuality: PrintQuality?
    var kind = PrinterKind.canon
    var isColor = true
    var copies = 1
    /// One per sheet, unless somebody wants as many as fit.
    var isTogether = false
    var offset = CGSize.zero
    var pages: ClosedRange<Int>
    /// The photo or page the tools act on.
    var selection = 0

    static let maximumCopies = 30

    private var job: (printer: Printer, id: Int)?
    private var work: Task<Void, Never>?

    init(items: [PrintItem]) {
        self.items = items
        adjustments = Array(repeating: Adjustment(), count: items.count)
        size = items.allSatisfy(\.isPhoto) ? .photo : .sheet
        pages = 1 ... max(1, items.count)
    }

    var paper: Paper { chosenPaper ?? loadedPaper ?? .letter }
    /// Photo paper is expensive: a draft on it is a waste.
    var quality: PrintQuality {
        let quality = chosenQuality ?? (paper.isPhoto ? .high : .draft)
        return kind.qualities.contains(quality) ? quality : kind.qualities[0]
    }
    /// The photo takes a fixed shape, and what doesn't fit is cut off.
    var isFramed: Bool { paper.isPhoto || size != .sheet }
    var isDocument: Bool { !items.contains(where: \.isPhoto) }

    var included: [Int] { Array(pages.lowerBound - 1 ..< min(pages.upperBound, items.count)) }

    var layout: PrintLayout {
        PrintLayout(ratios: included.map(shape), copies: copies, size: size, paper: paper, isTogether: isTogether, offset: offset)
    }

    /// Whether there is more than one thing to print, at a size that leaves room.
    var canShareSheet: Bool { layout.capacity > 1 && !paper.isPhoto && copies * included.count > 1 }
    private func printerCopies(_ layout: PrintLayout) -> Int { isTogether && layout.capacity > 1 ? 1 : copies }
    var sheetCount: Int { let layout = layout; return layout.sheets.count * printerCopies(layout) }

    func ratio(_ index: Int) -> CGFloat {
        let natural = items[index].size.ratio
        return adjustments[index].turns % 2 == 0 ? natural : 1 / natural
    }

    private func shape(_ index: Int) -> CGFloat {
        let ratio = ratio(index)
        guard !isFramed, let crop = adjustments[index].crop else { return ratio }
        return ratio * crop.width / crop.height
    }

    /// The shape a crop has to keep, when the size asks for one.
    func cropShape(_ index: Int) -> CGFloat? {
        guard isFramed, !adjustments[index].isWhole, let position = included.firstIndex(of: index),
              let placement = layout.sheets.lazy.flatMap(\.placements).first(where: { $0.item == position }) else { return nil }
        return placement.isTurned ? placement.frame.size.turned.ratio : placement.frame.size.ratio
    }

    func adjust(_ index: Int, _ adjustment: Adjustment) { adjustments[index] = adjustment }

    func turn(_ index: Int) { adjustments[index] = adjustments[index].turnedRight }

    private func fitCrops() {
        offset = .zero
        guard isFramed else { return }
        for index in adjustments.indices { adjustments[index].crop = nil }
    }

    func paint(_ sheet: PrintLayout.Sheet, _ context: CGContext, painter: (Int) -> PrintItem.Painter) {
        let included = included
        SheetPainter.paint(sheet, context, isFramed: isFramed) { position in
            let index = included[position]
            return (painter(index), items[index].size.ratio, adjustments[index])
        }
    }

    func print(on printer: Printer) {
        guard work == nil else { return }
        phase = .preparing
        work = Task {
            defer { work = nil }
            do {
                if printer.kind == .epson {
                    try await printOnEpson(printer)
                    phase = .done
                    return
                }
                let files = try await PrintJob(self, printer: printer).write()
                defer { for file in files { try? FileManager.default.removeItem(at: file) } }
                phase = .sending(0)
                var last: Int?
                for (index, file) in files.enumerated() {
                    last = try await deliver(file, to: printer) { value in
                        Task { @MainActor [weak self] in if case .sending = self?.phase { self?.phase = .sending((Double(index) + value) / Double(files.count)) } }
                    }
                    if let last { job = (printer, last) }
                }
                phase = .printing
                if let id = last {
                    job = (printer, id)
                    try await wait(for: id, on: printer)
                }
                job = nil
                phase = .done
            } catch is CancellationError {
                phase = .editing
            } catch let error as URLError where error.code == .cancelled {
                phase = .editing
            } catch {
                phase = .failed((error as? LocalizedError)?.errorDescription ?? "No se pudo imprimir.")
            }
        }
    }

    /// It keeps no list of jobs: a print is over when it goes back to rest
    /// with more sheets on its count than before.
    private func printOnEpson(_ printer: Printer) async throws {
        let epson = EpsonPrinter(host: printer.host, port: printer.port), print = PrintJob(self, printer: printer)
        let pages = try await print.writeForEpson()
        defer { for page in pages { try? FileManager.default.removeItem(at: page) } }
        let before = await epson.sheets()
        phase = .sending(0)
        job = (printer, 0)
        defer { job = nil }
        try await epson.send(print.parts(pages)) { value in
            Task { @MainActor [weak self] in if case .sending = self?.phase { self?.phase = .sending(value) } }
        }
        phase = .printing

        var misses = 0, rests = 0
        while rests < 4 {
            try await Task.sleep(for: .seconds(2))
            do {
                let status = try await printer.status()
                misses = 0
                rests = status.isBusy || status.need != nil ? 0 : rests + 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                misses += 1
                if misses == 4 { throw PrintFailure.unreachable }
            }
            if rests > 0, let before, let now = await epson.sheets(), now > before { return }
        }
        // It drops what it doesn't understand without a word.
        if before != nil { throw PrintFailure.refused }
    }

    /// Photos go one sheet at a time, and the printer only holds a few.
    private func deliver(_ file: URL, to printer: Printer, progress: @escaping @Sendable (Double) -> Void) async throws -> Int? {
        var waits = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await printer.send(file, progress: progress)
            } catch PrintFailure.busy where waits < 100 {
                waits += 1
                try await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// The sheet comes out after the printer has everything.
    private func wait(for id: Int, on printer: Printer) async throws {
        var misses = 0
        while misses < 5 {
            try await Task.sleep(for: .seconds(2))
            do {
                if try await printer.isDone(job: id) { return }
                misses = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                misses += 1
            }
        }
        throw PrintFailure.unreachable
    }

    func cancel() {
        if let job { Task { await job.printer.cancel(job: job.id) } }
        job = nil
        work?.cancel()
    }

    func edit() { phase = .editing }
}

nonisolated extension Adjustment {
    var turnedRight: Adjustment {
        var copy = self
        copy.turns = (turns + 1) % 4
        copy.crop = crop.map { CGRect(x: 1 - $0.maxY, y: $0.minX, width: $0.height, height: $0.width) }
        return copy
    }
}

/// Everything the printer needs, copied out of the session so it can be drawn
/// away from the screen.
nonisolated struct PrintJob: Sendable {
    let items: [PrintItem]
    let adjustments: [Adjustment]
    let layout: PrintLayout
    let isFramed: Bool
    let paper: Paper
    let quality: PrintQuality
    let isColor: Bool
    let copies: Int
    let printer: String

    @MainActor init(_ session: PrintSession, printer: Printer) {
        let layout = session.layout
        items = session.included.map { session.items[$0] }
        adjustments = session.included.map { session.adjustments[$0] }
        self.layout = layout
        isFramed = session.isFramed
        paper = session.paper
        quality = session.quality
        isColor = session.isColor
        copies = session.isTogether && layout.capacity > 1 ? 1 : session.copies
        self.printer = printer.uri
    }

    enum Format: String { case raster = "image/urf", photo = "image/jpeg" }

    /// A page of a document with pictures weighs too much as plain dots.
    private static let heaviestPage = 3_000_000
    private static let photoDPI: CGFloat = 300

    func request(_ format: Format) -> IPPRequest {
        var request = IPPRequest(.printJob, printer: printer)
        request.add(.name, "requesting-user-name", "Alfonso")
        request.add(.name, "job-name", "Imprimir")
        request.add(.mimeType, "document-format", format.rawValue)
        request.begin(.job)
        request.add(.integer, "copies", copies)
        request.add(.enumeration, "print-quality", quality.rawValue)
        request.add(.keyword, "print-color-mode", isColor ? "color" : "monochrome")
        request.add(.keyword, "sides", "one-sided")
        let margins = paper.margins
        request.addMedia(width: paper.units.width, height: paper.units.height, margins: (margins.vertical, margins.horizontal, margins.vertical, margins.horizontal), type: paper.isPhoto ? "photographic" : "stationery")
        request.begin(.end)
        return request
    }

    /// What to send, in order. Text goes as dots, which keeps its edges; photos
    /// go compressed, because the wifi of a printer is slow.
    @concurrent func write() async throws -> [URL] {
        if !items.contains(where: \.isPhoto), let file = try raster() { return [file] }
        return try layout.sheets.map { sheet in
            try Task.checkCancellation()
            return try autoreleasepool { try photo(sheet) }
        }
    }

    /// Every sheet in one file, or nothing when it is too heavy.
    private func raster() throws -> URL? {
        let url = PrintFiles.new("print")
        try request(.raster).data.write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        let raster = try AppleRaster(file: file, pages: layout.sheets.count, isColor: isColor, quality: quality.rawValue, step: quality.step)

        for sheet in layout.sheets {
            try Task.checkCancellation()
            try raster.addPage(size: sheet.isLandscape ? sheet.size.turned : sheet.size) { try paint(sheet, $0) }
            guard try file.offset() <= UInt64(Self.heaviestPage * layout.sheets.count) else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
        }
        return url
    }

    /// The printer fits a photo to the part of the sheet it can print, so the
    /// photo is exactly that part and nothing changes size.
    private func photo(_ sheet: PrintLayout.Sheet) throws -> URL {
        let page = sheet.isLandscape ? sheet.size.turned : sheet.size
        let margin = CGSize(width: CGFloat(paper.margins.horizontal) / 2540 * 72, height: CGFloat(paper.margins.vertical) / 2540 * 72)
        let scale = Self.photoDPI / 72
        let width = Int(((page.width - margin.width * 2) * scale).rounded()), height = Int(((page.height - margin.height * 2) * scale).rounded())
        let space = isColor ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        let info = isColor ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { throw PrintFailure.unreadable }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -margin.width, y: -margin.height)
        try paint(sheet, context)

        let data = NSMutableData()
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw PrintFailure.unreadable }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality == .draft ? 0.85 : 0.93, kCGImagePropertyDPIWidth: Self.photoDPI, kCGImagePropertyDPIHeight: Self.photoDPI] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw PrintFailure.unreadable }
        return try PrintFiles.keep(request(.photo).data + (data as Data), "print")
    }

    /// One file per sheet.
    @concurrent func writeForEpson() async throws -> [URL] {
        let raster = EpsonRaster(paper: paper, quality: quality, isColor: isColor)
        return try layout.sheets.map { sheet in
            let url = PrintFiles.new("epson")
            try Data().write(to: url)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            let painters = painters(sheet)
            try raster.write(to: file) { paint(sheet, $0, painters) }
            return url
        }
    }

    /// The whole job in order, with the copies.
    func parts(_ pages: [URL]) -> [EpsonPrinter.Part] {
        let all = (0 ..< copies).flatMap { _ in pages }
        let start = EpsonRaster(paper: paper, quality: quality, isColor: isColor).start
        return [.data(start)] + all.enumerated().flatMap { index, page in [.file(page), .data(EpsonRaster.endPage(isLast: index == all.count - 1))] } + [.data(EpsonRaster.end)]
    }

    private func paint(_ sheet: PrintLayout.Sheet, _ context: CGContext) throws { paint(sheet, context, painters(sheet)) }

    /// Loaded for this sheet and let go with it.
    private func painters(_ sheet: PrintLayout.Sheet) -> [Int: PrintItem.Painter] {
        let included = Set(sheet.placements.map(\.item))
        var painters: [Int: PrintItem.Painter] = [:]
        for item in included {
            let frame = sheet.placements.lazy.filter { $0.item == item }.map { max($0.frame.width, $0.frame.height) }.max() ?? 0
            let crop = adjustments[item].crop.map { min($0.width, $0.height) } ?? 0.7
            painters[item] = items[item].painter(side: frame / 72 * Self.photoDPI / crop, share: included.count)
        }
        return painters
    }

    private func paint(_ sheet: PrintLayout.Sheet, _ context: CGContext, _ painters: [Int: PrintItem.Painter]) {
        SheetPainter.standUp(sheet, context)
        SheetPainter.paint(sheet, context, isFramed: isFramed) { (painters[$0]!, items[$0].size.ratio, adjustments[$0]) }
    }
}
