import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers
import WebKit

/// Turns whatever arrives into photos and pages.
enum PrintLoader {
    enum Failure: LocalizedError {
        case unsupported, locked, empty, page

        var errorDescription: String? {
            switch self {
            case .unsupported: "Este tipo de archivo no se puede imprimir. Prueba con una foto, un PDF o un documento."
            case .locked: "El PDF tiene contraseña. Ábrelo, quítasela y vuelve a compartirlo."
            case .empty: "El archivo está vacío o dañado."
            case .page: "No se pudo abrir la página. Revisa tu internet y vuelve a intentar."
            }
        }
    }

    static func load(_ urls: [URL]) async throws -> [PrintItem] {
        var items: [PrintItem] = []
        for url in urls { items += try await load(url) }
        guard !items.isEmpty else { throw Failure.empty }
        return items
    }

    private static func load(_ url: URL) async throws -> [PrintItem] {
        guard url.isFileURL else { return try await pages(converted(url), skipsBlank: true) }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if type.conforms(to: .pdf) { return try await pages(url) }
        if type.conforms(to: .image) || type == .data, let photo = await photo(url) { return [photo] }
        guard !type.conforms(to: .audiovisualContent), !type.conforms(to: .archive), !type.conforms(to: .image), type != .data else { throw Failure.unsupported }
        return try await pages(converted(url), skipsBlank: true)
    }

    @concurrent static func photo(_ url: URL, isPhoto: Bool = true) async -> PrintItem? { PrintItem(image: url, isPhoto: isPhoto) }

    @concurrent private static func pages(_ url: URL, skipsBlank: Bool = false) async throws -> [PrintItem] {
        guard let document = CGPDFDocument(url as CFURL) else { throw Failure.empty }
        guard document.isUnlocked || document.unlockWithPassword("") else { throw Failure.locked }
        guard document.numberOfPages > 0 else { throw Failure.empty }
        let pages = (1 ... document.numberOfPages).compactMap { number in autoreleasepool { document.page(at: number).flatMap(PrintItem.init(page:)) } }
        guard skipsBlank else { return pages }
        // Converting a document often leaves an empty sheet at the end.
        let written = pages.filter { !$0.isBlank }
        return written.isEmpty ? Array(pages.prefix(1)) : written
    }

    /// Word, Excel, text and web pages: the system's own viewer lays them out
    /// on letter sheets.
    private static func converted(_ url: URL) async throws -> URL {
        let paper = Paper.letter.size
        let web = WKWebView(frame: CGRect(origin: .zero, size: paper))
        let loader = WebLoader()
        web.navigationDelegate = loader
        try await loader.load(url, in: web)

        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        // Word pages and slides bring their own margins.
        let hasMargins = ["doc", "docx"].contains(url.pathExtension.lowercased()) || UTType(filenameExtension: url.pathExtension)?.conforms(to: .presentation) == true
        let margin: CGFloat = hasMargins ? 0 : 30
        renderer.setValue(CGRect(origin: .zero, size: paper), forKey: "paperRect")
        renderer.setValue(CGRect(origin: .zero, size: paper).insetBy(dx: margin, dy: margin), forKey: "printableRect")
        guard renderer.numberOfPages > 0 else { throw Failure.empty }

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, CGRect(origin: .zero, size: paper), nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0 ..< renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        let file = PrintFiles.new("pdf")
        try data.write(to: file)
        return file
    }

    private final class WebLoader: NSObject, WKNavigationDelegate {
        private var waiting: CheckedContinuation<Void, Error>?

        func load(_ url: URL, in web: WKWebView) async throws {
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                if url.isFileURL { web.loadFileURL(url, allowingReadAccessTo: url) } else { web.load(URLRequest(url: url, timeoutInterval: 20)) }
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(30))
                    self?.finish(.failure(Failure.page))
                }
            }
            // Fonts and images settle just after the page says it is done.
            try await Task.sleep(for: .milliseconds(400))
        }

        private func finish(_ result: Result<Void, Error>) {
            waiting?.resume(with: result)
            waiting = nil
        }

        func webView(_: WKWebView, didFinish _: WKNavigation!) { finish(.success(())) }
        func webView(_: WKWebView, didFail _: WKNavigation!, withError _: Error) { finish(.failure(Failure.page)) }
        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError _: Error) { finish(.failure(Failure.page)) }
        func webViewWebContentProcessDidTerminate(_: WKWebView) { finish(.failure(Failure.page)) }
    }
}

/// A place for what is being printed. It is emptied when the next print starts.
nonisolated enum PrintFiles {
    private static let folder = FileManager.default.temporaryDirectory.appending(path: "printing")

    static func clean() { try? FileManager.default.removeItem(at: folder) }

    static func new(_ fileExtension: String) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: UUID().uuidString).appendingPathExtension(fileExtension)
    }

    /// Files that arrive are only ours while the system hands them over.
    static func keep(_ url: URL) throws -> URL {
        let copy = new(url.pathExtension)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    static func keep(_ data: Data, _ fileExtension: String) throws -> URL {
        let file = new(fileExtension)
        try data.write(to: file)
        return file
    }
}
