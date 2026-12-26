import ImageIO
import SwiftUI
import UIKit

/// What has been scanned and what is being scanned. It outlives the screen, so
/// closing it doesn't lose a page.
@Observable final class ScanStore {
    var settings = ScanSettings()
    var pages: [ScannedPage] = []
    var selection: ScannedPage.ID?
    private(set) var isScanning = false
    /// The sheet as it appears, and how much of it there is.
    private(set) var arriving: UIImage?
    var problem: String?

    private var work: Task<Void, Never>?
    private var background = UIBackgroundTaskIdentifier.invalid

    /// Once per launch: a screen can be made again with pages still around.
    private static let cleaning: Void = ScanFiles.clean()

    init() { Self.cleaning }

    var selected: Int? { pages.firstIndex { $0.id == selection } ?? (pages.isEmpty ? nil : 0) }

    func scan(on printer: Printer) {
        guard work == nil else { return }
        isScanning = true
        arriving = nil
        UIApplication.shared.isIdleTimerDisabled = true
        background = UIApplication.shared.beginBackgroundTask(withName: "scan") { [weak self] in self?.cancel(); self?.endBackground() }
        let settings = settings
        work = Task {
            do {
                let preview = ScanPreview { image in Task { @MainActor [weak self] in if self?.isScanning == true { self?.arriving = image } } }
                let data = try await Self.picture(settings, printer, preview)
                let page = try await ScannedPage.read(data, dpi: settings.detail.rawValue)
                pages.append(page)
                selection = page.id
            } catch is CancellationError {
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? "Vuelve a intentar."
            }
            work = nil
            isScanning = false
            arriving = nil
            UIApplication.shared.isIdleTimerDisabled = false
            endBackground()
        }
    }

    func cancel() { work?.cancel() }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    func turn(_ index: Int) { pages[index].turns = (pages[index].turns + 1) % 4 }

    func remove(_ index: Int) {
        pages.remove(at: index)
        selection = pages.isEmpty ? nil : pages[min(index, pages.count - 1)].id
    }

    func clear() {
        pages = []
        selection = nil
        ScanFiles.clean()
    }

    func pdf() async throws -> URL {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let time = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return try await ScannedPage.pdf(pages, name: "Escaneo \(day) \(String(format: "%02d.%02d", time.hour ?? 0, time.minute ?? 0))")
    }

    func images() async throws -> [URL] {
        var files: [URL] = []
        for page in pages { files.append(try await page.image()) }
        return files
    }

    private static func picture(_ settings: ScanSettings, _ printer: Printer, _ preview: ScanPreview) async throws -> Data {
        #if DEBUG
            if ProcessInfo.processInfo.environment["PRINTER"] == "ready" { return try await sample(settings, preview) }
        #endif
        return try await EpsonScanner(host: printer.host).scan(settings) { preview.show($0) }
    }

    #if DEBUG
        /// A letter on the glass, a little crooked, that takes a moment.
        private static func sample(_ settings: ScanSettings, _ preview: ScanPreview) async throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: settings.width, height: settings.height), unit = size.width / 100
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { context in
                UIColor(white: 0.62, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                context.cgContext.translateBy(x: 12 * unit, y: 8 * unit)
                context.cgContext.rotate(by: 0.03)
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 72 * unit, height: 100 * unit))
                NSAttributedString(string: "Recibo de ejemplo", attributes: [.font: UIFont.boldSystemFont(ofSize: 5 * unit)]).draw(at: CGPoint(x: 8 * unit, y: 8 * unit))
                UIColor.darkGray.setFill()
                for line in 0 ..< 14 { context.fill(CGRect(x: 8 * unit, y: CGFloat(20 + line * 5) * unit, width: CGFloat(line % 3 == 2 ? 34 : 56) * unit, height: 1.2 * unit)) }
            }
            for step in 1 ... 10 {
                try await Task.sleep(for: .milliseconds(400))
                preview.show(data.prefix(data.count * step / 10))
            }
            return data
        }
    #endif
}

/// Turns what has arrived into something to look at, without falling behind.
nonisolated final class ScanPreview: @unchecked Sendable {
    private let shown: @Sendable (UIImage) -> Void
    private let queue = DispatchQueue(label: "scan-preview", qos: .userInitiated)
    private let source = CGImageSourceCreateIncremental(nil)
    private let lock = NSLock()
    private var isWorking = false
    private var last = Date.distantPast

    init(shown: @escaping @Sendable (UIImage) -> Void) { self.shown = shown }

    func show(_ data: Data) {
        let isTurn = lock.withLock {
            guard !isWorking, Date.now.timeIntervalSince(last) > 0.6 else { return false }
            isWorking = true
            return true
        }
        guard isTurn else { return }
        queue.async { [self] in
            autoreleasepool {
                CGImageSourceUpdateData(source, data as CFData, false)
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary) { shown(UIImage(cgImage: image)) }
            }
            lock.withLock { isWorking = false; last = .now }
        }
    }
}
