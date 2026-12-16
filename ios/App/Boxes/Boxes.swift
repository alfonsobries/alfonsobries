import Foundation
import UIKit

nonisolated struct Box: Codable, Identifiable, Hashable, Sendable {
    nonisolated struct Item: Codable, Identifiable, Hashable, Sendable {
        let id: Int
        var name: String
        var quantity: Int
        var notes: String?
        var stickerUrl: URL?
    }

    let token: String
    var name: String
    var emoji: String
    var location: String?
    let publicUrl: URL
    var items: [Item]
    let updatedAt: Date?

    var id: String { token }
    var count: Int { items.reduce(0) { $0 + $1.quantity } }
}

/// Every box in the house and what is inside.
@Observable
final class BoxStore {
    struct Match: Identifiable {
        let item: Box.Item
        let box: Box
        var id: Int { item.id }
    }

    private(set) var boxes: [Box] = []
    private(set) var isLoading = false
    private(set) var failure: String?
    var problem: String?

    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache

    init(api: API, cache: DiskCache) {
        self.api = api
        self.cache = cache
        boxes = cache.read([Box].self, "boxes") ?? []
    }

    var itemCount: Int { boxes.reduce(0) { $0 + $1.count } }
    var locations: [String] { Array(Set(boxes.compactMap { $0.location?.orNil })).sorted { $0.localizedCompare($1) == .orderedAscending } }

    func box(_ token: String) -> Box? { boxes.first { $0.token == token } }

    func matches(_ search: String) -> [Match] {
        boxes.flatMap { box in
            box.items.filter { "\($0.name) \($0.notes ?? "")".localizedStandardContains(search) }.map { Match(item: $0, box: box) }
        }
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            boxes = try await api.get("boxes")
            failure = nil
            keep()
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    func save(_ box: Box?, name: String, emoji: String, location: String?) async throws -> Box {
        let body: [String: JSON] = ["name": .string(name), "emoji": .string(emoji), "location": JSON(location)]
        let saved: Box = try await box == nil ? api.send("POST", "boxes", body) : api.send("PATCH", "boxes/\(box!.token)", body)
        if let index = boxes.firstIndex(where: { $0.token == saved.token }) { boxes[index] = saved } else { boxes.insert(saved, at: 0) }
        keep()
        return saved
    }

    func delete(_ box: Box) async throws {
        try await api.perform("DELETE", "boxes/\(box.token)")
        boxes.removeAll { $0.token == box.token }
        keep()
    }

    /// Uploads the sticker and asks what it shows. The name is a suggestion:
    /// not getting one never stops the person.
    func upload(_ sticker: Data) async throws -> String { try await Upload.image(sticker, png: true, with: api) }

    func describe(_ path: String) async -> String? {
        nonisolated struct Suggestion: Decodable, Sendable { let name: String? }
        let suggestion: Suggestion? = try? await api.send("POST", "box-items/describe", ["image_path": .string(path)])
        return suggestion?.name
    }

    func save(_ item: Box.Item?, in token: String, name: String, quantity: Int, notes: String?, stickerPath: String?, moveTo: String? = nil) async throws {
        var body: [String: JSON] = ["name": .string(name), "quantity": .int(quantity), "notes": JSON(notes)]
        if let stickerPath { body["sticker_path"] = .string(stickerPath) }
        if let moveTo, moveTo != token { body["box"] = .string(moveTo) }
        let saved: Box.Item = try await item == nil ? api.send("POST", "boxes/\(token)/items", body) : api.send("PATCH", "box-items/\(item!.id)", body)

        for index in boxes.indices { boxes[index].items.removeAll { $0.id == saved.id && boxes[index].token != (moveTo ?? token) } }
        if let box = boxes.firstIndex(where: { $0.token == moveTo ?? token }) {
            if let index = boxes[box].items.firstIndex(where: { $0.id == saved.id }) { boxes[box].items[index] = saved } else { boxes[box].items.insert(saved, at: 0) }
        }
        keep()
    }

    func delete(_ item: Box.Item, in token: String) async throws {
        try await api.perform("DELETE", "box-items/\(item.id)")
        if let box = boxes.firstIndex(where: { $0.token == token }) { boxes[box].items.removeAll { $0.id == item.id } }
        keep()
    }

    private func keep() { cache.write(boxes, "boxes") }
}
