import SwiftUI

/// What was found, what was chosen and what is being cleaned. One for the whole
/// app, so closing the window doesn't lose the search.
@Observable
final class SpaceStore {
    static let shared = SpaceStore()

    enum Work: Equatable {
        case idle, cleaning(done: Int, total: Int, title: String)
        case finished(freed: Int64, trashed: Int, problems: [String])
    }

    private(set) var items: [String: SpaceItem] = [:]
    /// Files and folders added by hand from the map or the lists of files.
    private(set) var added: [String: SpaceItem] = [:]
    private(set) var marked: Set<String> = []
    private(set) var isSearching = false
    private(set) var searchedAt: Date?
    private(set) var space = Disk.space()
    private(set) var hasFullAccess = SpaceRoots.hasFullAccess
    private(set) var records: [SpaceRecord] = []
    private(set) var work = Work.idle
    private(set) var map: SpaceMap?
    private(set) var mapped = 0
    private(set) var isMapping = false
    private(set) var repeated: [[BigFile]]?
    var problem: String?
    /// The page of the window, so the menu bar can open the one it names.
    var place: SpaceWindow.Place? = .summary

    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var mapping: Task<Void, Never>?
    @ObservationIgnored private let cleaner = SpaceCleaner()

    var isCleaning: Bool { if case .cleaning = work { true } else { false } }
    var isLow: Bool { space.total > 0 && space.free < space.total / 10 }
    var chosen: [SpaceItem] { marked.compactMap { items[$0] ?? added[$0] }.sorted { ($0.freed, $1.id) > ($1.freed, $0.id) } }
    var ready: [SpaceItem] { items.values.filter(\.isReady) }

    func items(in section: SpaceKind.Section) -> [SpaceItem] { items.values.filter { $0.kind.section == section } }

    func refresh() {
        space = Disk.space()
        hasFullAccess = SpaceRoots.hasFullAccess
    }

    // MARK: Searching

    func openWindow() {
        refresh()
        records = cleaner.history.load()
        // Nothing is searched until somebody asks: it is heavy for a busy Mac.
        if items.isEmpty, !isSearching, let last = SpaceMemory.load() {
            items = last.items
            searchedAt = last.date
        }
    }

    /// Nobody is waiting for it once the window is closed.
    func closeWindow() {
        stopLooking()
        mapping?.cancel()
        isMapping = false
    }

    func stopLooking() {
        search?.cancel()
        isSearching = false
    }

    func look(isDeep: Bool = false) {
        guard !isCleaning else { return }
        search?.cancel()
        isSearching = true
        let events = SpaceScan.run(roots: SpaceRoots.all, isDeep: isDeep)
        search = Task(priority: .utility) {
            // Hundreds of results come at once: the screen takes them in batches.
            var batch: [SpaceEvent] = [], seen: Set<String> = [], small: Set<String> = [], last = ContinuousClock.now
            for await event in events {
                if Task.isCancelled { return }
                batch.append(event)
                if case let .found(item) = event { seen.insert(item.id) }
                if case let .gone(id) = event { seen.remove(id); small.insert(id) }
                if last.duration(to: .now) > .milliseconds(250) {
                    take(batch)
                    batch = []
                    last = .now
                }
            }
            if Task.isCancelled { return }
            take(batch)
            items = items.filter { seen.contains($0.key) }
            marked = marked.filter { items[$0] != nil || added[$0] != nil }
            isSearching = false
            searchedAt = .now
            SpaceMemory.save(items.values, small: small, isWhole: true)
            refresh()
        }
    }

    private func take(_ events: [SpaceEvent]) {
        var next = items
        for event in events {
            switch event {
            case let .found(item):
                // Until the new size comes, the last one is better than none.
                var item = item
                if item.size == nil { item.size = next[item.id]?.size }
                next[item.id] = item
                if !item.canChoose { marked.remove(item.id) }
            case let .gone(id): next[id] = nil
            case .ended: break
            }
        }
        items = next
    }

    func makeMap() {
        guard !isMapping else { return }
        isMapping = true
        mapped = 0
        repeated = nil
        mapping = Task(priority: .utility) {
            let map = await SpaceMap.scan { count in Task { @MainActor in SpaceStore.shared.mapped = count } }
            if Task.isCancelled { return }
            self.map = map
            isMapping = false
            refresh()
            let repeated = await SpaceMap.repeated(map.files)
            if !Task.isCancelled { self.repeated = repeated }
        }
    }

    // MARK: Choosing

    func isMarked(_ item: SpaceItem) -> Bool { marked.contains(item.id) }

    func mark(_ chosen: some Collection<SpaceItem>, _ on: Bool) {
        let ids = chosen.filter(\.canChoose).map(\.id)
        if on { marked.formUnion(ids) } else { marked.subtract(ids) }
    }

    func toggle(_ ids: Set<String>) {
        let some = ids.compactMap { items[$0] ?? added[$0] }.filter(\.canChoose)
        mark(some, !some.allSatisfy(isMarked))
    }

    func clearChoice() { marked = [] }

    /// Changes the choice for the least costly things that add up to a goal.
    func choose(toFree goal: Int64) {
        marked = Set(SpacePlan.pick(items.values, toFree: goal).map(\.id))
        if chosen.freed < goal { problem = "Sin riesgo solo se llega a \(SpaceText.bytes(chosen.freed)). Lo demás, como worktrees, modelos y archivos, elígelo tú." }
    }

    /// What the search already knows of a path, which knows how to delete it better.
    func known(_ path: String) -> SpaceItem? { items.values.first { $0.paths == [path] } ?? added["files:" + path] }

    func isMarked(path: String) -> Bool { known(path).map(isMarked) ?? false }

    func toggle(path: String, size: Int64, modified: Date?) {
        if let item = known(path) {
            if !item.canChoose { problem = item.note } else { mark([item], !isMarked(item)) }
            return
        }
        if let refusal = SpaceShield().refusal(path, action: .trash) { problem = refusal; return }
        let item = SpaceItem(.files, title: (path as NSString).lastPathComponent, owner: SpaceText.path((path as NSString).deletingLastPathComponent), paths: [path], action: .trash,
                             verdict: .review("Lo elegiste a mano"), size: DiskSize(used: size, freed: size), lastUsed: modified)
        added[item.id] = item
        marked.insert(item.id)
    }

    /// What is heavy inside a worktree and can be made again.
    func heavy(in worktree: SpaceItem) -> [SpaceItem] { items.values.filter { $0.checkout == worktree.checkout && $0.kind != .worktrees && $0.canChoose } }

    // MARK: Cleaning

    func clean() async {
        let list = SpaceItem.inOrder(chosen)
        guard !list.isEmpty, !isCleaning else { return }
        search?.cancel()
        if isSearching { isSearching = false }
        let before = Disk.unused()
        var problems: [String] = [], gone: Set<String> = [], trashed = 0
        for (index, item) in list.enumerated() {
            work = .cleaning(done: index, total: list.count, title: item.title)
            let outcome = await cleaner.clean(item)
            if let problem = outcome.problem { problems.append("\(item.title): \(problem)") } else {
                gone.formUnion(item.paths)
                if item.goesToTrash { trashed += 1 }
                items[item.id] = nil
                added[item.id] = nil
                if item.kind == .worktrees { items = items.filter { $0.value.checkout != item.path } }
            }
            marked.remove(item.id)
        }
        marked = marked.filter { items[$0] != nil || added[$0] != nil }
        if let map, !gone.isEmpty {
            let files = map.files.filter { file in !gone.contains { file.path == $0 || file.path.hasPrefix($0 + "/") } }
            if let root = map.root.removing(gone) { self.map = SpaceMap(root: root, files: files, unreadable: map.unreadable) }
            repeated = repeated?.map { $0.filter { file in files.contains(file) } }.filter { $0.count > 1 }
        }
        records = cleaner.history.load()
        refresh()
        work = .finished(freed: max(0, Disk.unused() - before), trashed: trashed, problems: problems)
    }

    func finish() { work = .idle }

    func restore(_ record: SpaceRecord) {
        problem = cleaner.restore(record)
        records = cleaner.history.load()
    }
}
