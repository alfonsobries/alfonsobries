import Foundation

/// A conversation on screen. `AssistantThread` talks to the family API and
/// `MachineThread` to the Mac; the views only know this.
@Observable
class ChatThread: Identifiable {
    enum Phase: Equatable { case idle, loading, failed(String) }

    let id: String
    var title: String?
    var messages: [ChatMessage] = []
    var phase: Phase = .idle
    var hasOlder = false
    var isLoadingOlder = false
    /// The question the screen scrolls to the top so its answer has room.
    var pinned: String?

    init(id: String, title: String? = nil) {
        self.id = id
        self.title = title
    }

    var isNew: Bool { messages.isEmpty && phase == .idle }
    var isResponding: Bool { messages.last.map { $0.role == .assistant && $0.isWorking } ?? false }
    var acceptsAudio: Bool { false }
    var acceptsFiles: Bool { false }

    func open() async {}
    func close() {}
    func loadOlder() async {}
    func send(_: Draft) {}
    func stop() {}
    func retry(_: ChatMessage) {}

    final func update(_ id: String, _ change: (inout ChatMessage) -> Void) {
        guard let index = messages.lastIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}
