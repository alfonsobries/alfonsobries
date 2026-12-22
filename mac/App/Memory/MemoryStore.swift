import SwiftUI

/// What is open and what was chosen to close. It only looks when asked.
@Observable
final class MemoryStore {
    static let shared = MemoryStore()

    private(set) var items: [MemoryItem] = []
    private(set) var status = MemoryStatus.read()
    private(set) var marked: Set<String> = []
    private(set) var isLooking = false
    private(set) var closing: String?
    private(set) var lookedAt: Date?
    var problems: [String] = []

    var ready: [MemoryItem] { items.filter(\.isReady) }
    var chosen: [MemoryItem] { items.filter { marked.contains($0.id) } }

    func refreshStatus() { status = MemoryStatus.read() }

    func look() async {
        guard !isLooking, closing == nil else { return }
        isLooking = true
        items = await MemoryScan.run()
        marked = marked.intersection(items.filter(\.canChoose).map(\.id))
        refreshStatus()
        lookedAt = .now
        isLooking = false
    }

    func mark(_ some: [MemoryItem], _ on: Bool) {
        let ids = some.filter(\.canChoose).map(\.id)
        if on { marked.formUnion(ids) } else { marked.subtract(ids) }
    }

    func clearChoice() { marked = [] }

    func close() async {
        var failed: [String] = []
        for item in chosen {
            closing = item.title
            if let problem = await MemoryCloser.close(item) { failed.append("\(item.title): \(problem)") } else { items.removeAll { $0.id == item.id } }
            marked.remove(item.id)
        }
        closing = nil
        problems = failed
        await look()
    }
}

extension Collection<MemoryItem> {
    nonisolated var memory: Int64 { reduce(0) { $0 + $1.memory } }
}
