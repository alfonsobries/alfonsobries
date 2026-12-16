import Foundation

nonisolated struct ChatSummary: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var title: String?
    let isMain: Bool
    let preview: String?
    let lastMessageAt: Date?
}

/// The chat tab: which conversation is open and the list of all of them.
@Observable
final class ChatStore {
    enum Mode: String, CaseIterable { case assistant, machine }

    private(set) var chats: [ChatSummary] = []
    private(set) var isLoading = false
    private(set) var problem: String?
    private(set) var thread: ChatThread
    private(set) var mode: Mode = .assistant

    @ObservationIgnored private let api: API
    @ObservationIgnored private let realtime: Realtime
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var listener: UUID?

    init(api: API, realtime: Realtime, person: Person) {
        self.api = api
        self.realtime = realtime
        cache = DiskCache(name: "chat-\(person.id)")
        thread = AssistantThread(api: api, realtime: realtime, cache: cache)
        chats = cache.read([ChatSummary].self, "list") ?? []
        realtime.subscribe("private-home.\(person.id)")
        realtime.subscribe("private-expenses")
        observe()
        listener = realtime.listen { [weak self] message in
            if message.event == "home.chat" { Task { await self?.refresh() } }
        }
    }

    func startNew(_ mode: Mode? = nil) {
        let mode = mode ?? self.mode
        if thread.isNew, mode == self.mode { return }
        self.mode = mode
        show(mode == .assistant ? AssistantThread(api: api, realtime: realtime, cache: cache) : MachineThread(machine: .shared))
    }

    func open(_ chat: ChatSummary) {
        guard chat.id != thread.id else { return }
        mode = .assistant
        show(AssistantThread(id: chat.id, title: chat.title, exists: true, api: api, realtime: realtime, cache: cache))
    }

    func open(_ session: MachineSession) {
        guard session.id != (thread as? MachineThread)?.sessionID else { return }
        mode = .machine
        show(MachineThread(machine: .shared, session: session))
    }

    func refresh(search: String = "") async {
        if chats.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            let fresh: [ChatSummary] = try await api.get("chats", ["search": search.orNil])
            guard !Task.isCancelled else { return }
            chats = fresh
            problem = nil
            if thread.title == nil { thread.title = fresh.first { $0.id == thread.id }?.title }
            if search.isEmpty { cache.write(fresh, "list") }
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
            if !search.isEmpty {
                // Without a connection, what's on the phone is still searchable.
                let saved = cache.read([ChatSummary].self, "list") ?? []
                chats = saved.filter { "\($0.title ?? "") \($0.preview ?? "")".localizedStandardContains(search) }
            }
        }
    }

    func rename(_ chat: ChatSummary, to title: String) async throws {
        let fresh: ChatSummary = try await api.send("PATCH", "chats/\(chat.id)", ["title": .string(title)])
        if let index = chats.firstIndex(where: { $0.id == chat.id }) { chats[index] = fresh }
        if thread.id == chat.id { thread.title = fresh.title }
        cache.write(chats, "list")
    }

    func delete(_ chat: ChatSummary) async throws {
        try await api.perform("DELETE", "chats/\(chat.id)")
        chats.removeAll { $0.id == chat.id }
        cache.write(chats, "list")
        cache.remove("chat-\(chat.id)")
        if thread.id == chat.id { show(AssistantThread(api: api, realtime: realtime, cache: cache)) }
    }

    func leaveMachine() {
        if mode == .machine { startNew(.assistant) }
    }

    private func show(_ next: ChatThread) {
        thread.close()
        thread = next
        observe()
    }

    private func observe() {
        (thread as? AssistantThread)?.onActivity = { [weak self] in Task { await self?.refresh() } }
    }
}
