import Foundation
import Observation

nonisolated struct Translation: Codable, Identifiable, Equatable, Sendable {
    nonisolated struct Message: Codable, Equatable, Sendable { let id: Int; let role: String; let content: String?; let status: String }
    let id: Int
    let title: String?
    var messages: [Message]?
    let updatedAt: Date?
    let lastMessage: String?

    /// The answer carries the text to copy in a code block and, for English,
    /// advice after it.
    static func split(_ answer: String) -> (text: String, advice: String?) {
        guard let open = answer.range(of: "```") else { return (answer.trimmed, nil) }
        let rest = answer[open.upperBound...]
        // The fence's first line may name a language.
        let body = rest.firstIndex(of: "\n").map { rest[rest.index(after: $0)...] } ?? rest
        guard let close = body.range(of: "```") else { return (String(body).trimmed, nil) }
        return (String(body[..<close.lowerBound]).trimmed, String(body[close.upperBound...]).orNil)
    }
}

@Observable
final class TranslatorStore {
    enum Phase: Equatable { case writing, working, done, failed(String) }

    var input = ""
    private(set) var phase: Phase = .writing
    private(set) var result = ""
    private(set) var advice: String?
    private(set) var history: [Translation] = []
    private(set) var current: Int?

    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var work: Task<Void, Never>?

    init(api: API, cacheName: String) {
        self.api = api
        cache = DiskCache(name: cacheName)
        history = cache.read([Translation].self, "translations") ?? []
    }

    func refresh() async {
        guard let fresh: [Translation] = try? await api.get("conversations", ["assistant": "translator"]) else { return }
        history = fresh
        cache.write(fresh, "translations")
    }

    func translate() {
        guard let text = input.orNil else { return }
        current = nil
        run { [api] in
            nonisolated struct Assistant: Decodable, Sendable { let id: Int; let slug: String }
            let assistants: [Assistant] = try await api.get("assistants")
            guard let id = assistants.first(where: { $0.slug == "translator" })?.id else { throw APIError.unreadable }
            let created: Translation = try await api.send("POST", "conversations", ["assistant_id": .int(id), "content": .string(text)])
            return created.id
        }
    }

    /// Asks for a change to the answer, such as another tone.
    func adjust(_ request: String) {
        guard let current else { return }
        run { [api] in
            try await api.perform("POST", "conversations/\(current)/messages", ["content": .string(request)])
            return current
        }
    }

    private func run(_ start: @escaping () async throws -> Int) {
        work?.cancel()
        phase = .working
        work = Task {
            do {
                let id = try await start()
                current = id
                for _ in 0 ..< 120 {
                    try await Task.sleep(for: .milliseconds(700))
                    let conversation: Translation = try await api.get("conversations/\(id)")
                    guard let answer = conversation.messages?.last, answer.role == "assistant" else { continue }
                    if answer.status == "completed" { show(answer.content ?? ""); await refresh(); return }
                    if answer.status == "failed" { throw APIError.rejected(status: 0, message: "No se pudo traducir. Intenta de nuevo.") }
                }
                throw APIError.rejected(status: 0, message: "Está tardando demasiado. Intenta de nuevo.")
            } catch is CancellationError {
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    func open(_ translation: Translation) {
        work?.cancel()
        input = translation.title ?? ""
        current = translation.id
        show(translation.lastMessage ?? "")
        // The list only has the start of a long text.
        work = Task {
            guard let full: Translation = try? await api.get("conversations/\(translation.id)"), !Task.isCancelled else { return }
            input = full.messages?.first { $0.role == "user" }?.content ?? input
            if let answer = full.messages?.last(where: { $0.role == "assistant" && $0.status == "completed" })?.content { show(answer) }
        }
    }

    func clear() {
        work?.cancel()
        input = ""
        result = ""
        advice = nil
        current = nil
        phase = .writing
    }

    func delete(_ translation: Translation) async {
        guard (try? await api.perform("DELETE", "conversations/\(translation.id)")) != nil else { return }
        history.removeAll { $0.id == translation.id }
        cache.write(history, "translations")
        if current == translation.id { clear() }
    }

    private func show(_ answer: String) {
        (result, advice) = Translation.split(answer)
        phase = .done
    }
}
