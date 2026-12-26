import CoreSpotlight
import UIKit

/// Puts the documents in the phone's own search, by name only: what they say
/// never goes there.
enum Spotlight {
    static func index(_ documents: [WalletDocument]) {
        let icon = thumbnail(of: .wallet)
        let items = documents.map { document in
            let details = CSSearchableItemAttributeSet(contentType: .content)
            details.title = document.title
            details.displayName = document.title
            details.contentDescription = "Abrir en Wallet"
            details.keywords = ["documento", "identificación"]
            details.thumbnailData = icon
            let item = CSSearchableItem(uniqueIdentifier: "alfonsobries://wallet/\(document.id)", domainIdentifier: "wallet", attributeSet: details)
            item.expirationDate = .distantFuture
            return item
        }
        Task {
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: ["wallet"])
            try? await index.indexSearchableItems(items)
        }
    }

    static func clear() { Task { try? await CSSearchableIndex.default().deleteAllSearchableItems() } }

    /// The link of what was chosen in the search.
    static func link(in activity: NSUserActivity) -> URL? {
        (activity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(URL.init(string:))
    }

    private static func thumbnail(of app: MiniApp) -> Data? {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        return UIGraphicsImageRenderer(bounds: bounds).pngData { _ in
            UIBezierPath(roundedRect: bounds, cornerRadius: 14).addClip()
            UIImage(resource: app.icon).draw(in: bounds)
        }
    }
}
