import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What opens when somebody picks Alfonso in the share sheet of any app.
final class ShareViewController: UIViewController {
    private let finder = PrinterFinder()

    override func viewDidLoad() {
        super.viewDidLoad()
        PrintFiles.clean()
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let flow = PrintFlow(load: { try await PrintLoader.load(try await Self.files(providers)) }, finder: finder) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: flow.tint(.indigo).task { [finder] in await finder.run() })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        // A swipe down in the middle of a print would lose it.
        isModalInPresentation = true
    }

    private static func files(_ providers: [NSItemProvider]) async throws -> [URL] {
        var files: [URL] = []
        for provider in providers {
            if let file = try await file(provider) { files.append(file) }
        }
        guard !files.isEmpty else { throw PrintLoader.Failure.unsupported }
        return files
    }

    private static func file(_ provider: NSItemProvider) async throws -> URL? {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let isLink: (UTType) -> Bool = { $0.conforms(to: .url) }
        // A document may offer a picture of itself: the document wins.
        let type = types.first { $0.conforms(to: .pdf) } ?? types.first { $0.conforms(to: .image) } ?? types.first { $0.conforms(to: .data) && !isLink($0) && !$0.conforms(to: .plainText) } ?? types.first { $0.conforms(to: .data) && !isLink($0) && !types.contains(where: isLink) }
        if let type, let file = try? await copy(provider, type) { return file }
        if provider.canLoadObject(ofClass: UIImage.self), let data = await image(provider)?.jpegData(compressionQuality: 0.95) { return try PrintFiles.keep(data, "jpg") }
        guard let link = await link(provider) else { return nil }
        return link.isFileURL ? try PrintFiles.keep(link) : link
    }

    private static func copy(_ provider: NSItemProvider, _ type: UTType) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type) { url, _, error in
                continuation.resume(with: Result {
                    guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                    if !url.pathExtension.isEmpty { return try PrintFiles.keep(url) }
                    let copy = PrintFiles.new(type.preferredFilenameExtension ?? "")
                    try FileManager.default.copyItem(at: url, to: copy)
                    return copy
                })
            }
        }
    }

    private static func image(_ provider: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { continuation in _ = provider.loadObject(ofClass: UIImage.self) { image, _ in continuation.resume(returning: image as? UIImage) } }
    }

    private static func link(_ provider: NSItemProvider) async -> URL? {
        guard provider.canLoadObject(ofClass: URL.self) else { return nil }
        return await withCheckedContinuation { continuation in _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) } }
    }
}
