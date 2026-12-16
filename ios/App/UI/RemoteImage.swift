import SwiftUI
import UIKit

/// Loads and keeps pictures, decoded at the size they are shown so long lists
/// scroll without hitches.
actor ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 400 << 20)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    private init() { memory.totalCostLimit = 120 << 20 }

    func image(_ url: URL, side: CGFloat) async -> UIImage? {
        // A signed address changes on every request; its path doesn't.
        let key = "\(url.host() ?? "")\(url.path())@\(Int(side))"
        if let cached = memory.object(forKey: key as NSString) { return cached }
        if let task = loading[key] { return await task.value }

        let task = Task<UIImage?, Never> { [session] in
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return Self.decode(data, side: side)
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }

    nonisolated static func decode(_ data: Data, side: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: side * 3,
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    var side: CGFloat = 200
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode).transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url?.path()) {
            guard let url else { return image = nil }
            let loaded = await ImageStore.shared.image(url, side: side)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
