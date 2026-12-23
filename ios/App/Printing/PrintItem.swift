import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo, or a page of a document, ready to be drawn at any size.
nonisolated struct PrintItem: Identifiable, @unchecked Sendable {
    enum Source { case image(URL), page(CGPDFPage) }

    let id = UUID()
    let source: Source
    /// Small enough to hold many of them.
    let preview: CGImage

    var size: CGSize { CGSize(width: preview.width, height: preview.height) }
    let isPhoto: Bool

    private static let previewSide = 1400
    /// Enough for a full sheet, and little enough for the share sheet, where
    /// the system closes whatever takes too much memory.
    private static let printSide = 2600

    /// A scanned page is an image that behaves like a document.
    init?(image url: URL, isPhoto: Bool = true) {
        guard let image = Self.image(url, side: Self.previewSide), let preview = Self.compact(image) else { return nil }
        source = .image(url)
        self.preview = preview
        self.isPhoto = isPhoto
    }

    init?(page: CGPDFPage) {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 1, box.height > 1 else { return nil }
        let size = page.rotationAngle % 180 == 0 ? box.size : box.size.turned
        let scale = CGFloat(Self.previewSide) / max(size.width, size.height)
        let width = max(1, Int(size.width * scale)), height = max(1, Int(size.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(full)
        Self.draw(page, in: full, context)
        guard let preview = context.makeImage().flatMap(Self.compact) else { return nil }
        source = .page(page)
        self.preview = preview
        isPhoto = false
    }

    /// Kept compressed and read when drawn, so a long document stays light.
    private static func compact(_ image: CGImage) -> CGImage? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85, kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1)] as CFDictionary)
        guard CGImageDestinationFinalize(target), let source = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    var isBlank: Bool {
        let width = 200, height = max(1, Int(200 / size.ratio))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else { return false }
        context.interpolationQuality = .high
        context.draw(preview, in: CGRect(x: 0, y: 0, width: width, height: height))
        return UnsafeRawBufferPointer(start: data, count: width * height).allSatisfy { $0 > 250 }
    }

    /// Reads a photo already turned the way it was taken.
    private static func image(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    /// The version to print, loaded when its turn comes with the pixels it
    /// needs. Photos that share a sheet also share the memory.
    func painter(side: CGFloat, share: Int) -> Painter {
        switch source {
        case let .image(url):
            let limit = CGFloat(Self.printSide) / CGFloat(max(1, share)).squareRoot()
            return Painter(image: Self.image(url, side: Int(min(max(side, 600), limit))) ?? preview)
        case let .page(page): return Painter(page: page)
        }
    }

    /// Pages stay sharp at any size, so they are drawn and never enlarged. The
    /// context's origin is at the bottom left, as the document expects.
    fileprivate static func draw(_ page: CGPDFPage, in rect: CGRect, _ context: CGContext) {
        let box = page.getBoxRect(.cropBox)
        let angle = ((page.rotationAngle % 360) + 360) % 360
        let size = angle % 180 == 0 ? box.size : box.size.turned
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: -CGFloat(angle) * .pi / 180)
        context.translateBy(x: -box.midX, y: -box.midY)
        context.drawPDFPage(page)
        context.restoreGState()
    }

    struct Painter {
        fileprivate var image: CGImage?
        fileprivate var page: CGPDFPage?

        init(image: CGImage) { self.image = image }
        fileprivate init(page: CGPDFPage) { self.page = page }

        /// Fills the rectangle, in a context with its origin at the top left.
        func paint(_ context: CGContext, in rect: CGRect) {
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            let flat = CGRect(origin: .zero, size: rect.size)
            if let image { context.draw(image, in: flat) }
            if let page { PrintItem.draw(page, in: flat, context) }
            context.restoreGState()
        }
    }
}

/// Draws a sheet. The preview and the printer go through here, so what one
/// sees is what comes out.
nonisolated enum SheetPainter {
    static func paint(_ sheet: PrintLayout.Sheet, _ context: CGContext, isFramed: Bool, item: (Int) -> (painter: PrintItem.Painter, ratio: CGFloat, adjustment: Adjustment)) {
        for placement in sheet.placements {
            let (painter, natural, adjustment) = item(placement.item)
            context.saveGState()
            context.clip(to: placement.frame)
            context.translateBy(x: placement.frame.midX, y: placement.frame.midY)
            if placement.isTurned { context.rotate(by: .pi / 2) }
            let frame = placement.isTurned ? placement.frame.size.turned : placement.frame.size

            let ratio = adjustment.turns % 2 == 0 ? natural : 1 / natural
            let region = adjustment.region(content: ratio, frame: isFramed ? frame.ratio : nil)
            let shape = ratio * region.width / region.height
            let shown = CGSize(width: min(frame.width, frame.height * shape), height: min(frame.height, frame.width / shape))
            context.clip(to: CGRect(x: -shown.width / 2, y: -shown.height / 2, width: shown.width, height: shown.height))

            let whole = CGSize(width: shown.width / region.width, height: shown.height / region.height)
            context.translateBy(x: (0.5 - region.midX) * whole.width, y: (0.5 - region.midY) * whole.height)
            context.rotate(by: CGFloat(adjustment.turns) * .pi / 2)
            let upright = adjustment.turns % 2 == 0 ? whole : whole.turned
            painter.paint(context, in: CGRect(x: -upright.width / 2, y: -upright.height / 2, width: upright.width, height: upright.height))
            context.restoreGState()
        }
    }

    /// Stands a landscape sheet up, which is the only way the printer takes it.
    static func standUp(_ sheet: PrintLayout.Sheet, _ context: CGContext) {
        guard sheet.isLandscape else { return }
        context.translateBy(x: sheet.size.height, y: 0)
        context.rotate(by: .pi / 2)
    }
}
