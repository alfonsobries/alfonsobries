import Foundation

/// A chat with the family assistant. Answers arrive in pieces over the live
/// connection; asking for the message covers whatever the connection missed.
@Observable
final class AssistantThread: ChatThread {
    @ObservationIgnored private let api: API
    @ObservationIgnored private let realtime: Realtime
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var listener: UUID?
    @ObservationIgnored private var follower: Task<Void, Never>?
    @ObservationIgnored private var drafts: [String: Draft] = [:]
    /// Pieces that beat the response telling which message they belong to.
    @ObservationIgnored private var early: [Int: String] = [:]
    @ObservationIgnored private var lastPiece = Date.distantPast
    @ObservationIgnored private var exists: Bool

    var onActivity: (() -> Void)?

    override var acceptsAudio: Bool { true }

    init(id: String = UUID().uuidString.lowercased(), title: String? = nil, exists: Bool = false, api: API, realtime: Realtime, cache: DiskCache) {
        self.api = api
        self.realtime = realtime
        self.cache = cache
        self.exists = exists
        super.init(id: id, title: title)
    }

    private nonisolated struct Page: Decodable, Sendable { let data: [HomeMessage]; let hasMore: Bool }

    override func open() async {
        if listener == nil { listener = realtime.listen { [weak self] in self?.receive($0) } }
        guard exists else { return }

        if messages.isEmpty, let saved = cache.read([ChatMessage].self, "chat-\(id)") { messages = saved }
        if messages.isEmpty { phase = .loading }

        do {
            let page = try await page(before: nil)
            merge(page.data.reversed().map(\.chatMessage))
            hasOlder = page.hasMore
            phase = .idle
            save()
            follow()
        } catch is CancellationError {
            if messages.isEmpty { phase = .idle }
        } catch {
            phase = messages.isEmpty ? .failed(error.localizedDescription) : .idle
        }
    }

    override func close() {
        listener.map(realtime.stopListening)
        listener = nil
        follower?.cancel()
        follower = nil
        save()
    }

    override func loadOlder() async {
        guard hasOlder, !isLoadingOlder, let oldest = messages.first(where: { $0.remoteID != nil })?.remoteID else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        guard let page = try? await page(before: oldest) else { return }
        let known = Set(messages.compactMap(\.remoteID))
        messages.insert(contentsOf: page.data.reversed().map(\.chatMessage).filter { !known.contains($0.remoteID ?? -1) }, at: 0)
        hasOlder = page.hasMore
    }

    override func send(_ draft: Draft) {
        let key = UUID().uuidString.lowercased()
        var question = ChatMessage(id: key, role: .user, status: .sending)
        question.text = draft.text.trimmed
        question.pictures = draft.photos.map { .init(id: $0.id.uuidString, local: $0.data) }
        if let recording = draft.recording { question.audio = .init(url: recording.url, duration: recording.duration) }

        drafts[key] = draft
        messages.append(question)
        messages.append(ChatMessage(id: "answer-\(key)", role: .assistant, status: .pending))
        pinned = key
        Task { await deliver(key) }
    }

    override func retry(_ message: ChatMessage) {
        if message.role == .user {
            guard drafts[message.id] != nil else { return }
            update(message.id) { $0.status = .sending; $0.error = nil }
            if !messages.contains(where: { $0.id == "answer-\(message.id)" }) {
                messages.append(ChatMessage(id: "answer-\(message.id)", role: .assistant, status: .pending))
            }
            Task { await deliver(message.id) }
            return
        }

        guard let remoteID = message.remoteID else { return }
        update(message.id) { $0.status = .pending; $0.error = nil; $0.text = "" }

        Task {
            do {
                let fresh: HomeMessage = try await api.send("POST", "home/messages/\(remoteID)/retry")
                apply(fresh)
                follow()
            } catch {
                update(message.id) { $0.status = .failed; $0.error = error.localizedDescription }
            }
        }
    }

    override func stop() {
        guard let answer = messages.last, answer.isWorking, let remoteID = answer.remoteID else { return }
        Task { try? await api.perform("POST", "home/messages/\(remoteID)/stop") }
    }

    private func page(before: Int?) async throws -> Page {
        try API.decode(Page.self, from: await api.data("GET", "chats/\(id)/messages", query: ["before": before.map(String.init)]))
    }

    private nonisolated struct Receipt: Decodable, Sendable { let message: HomeMessage; let reply: HomeMessage }

    private func deliver(_ key: String) async {
        guard let draft = drafts[key] else { return }

        do {
            var body: [String: JSON] = ["chat_id": .string(id), "client_key": .string(key)]
            if let text = draft.text.orNil { body["content"] = .string(text) }

            if !draft.photos.isEmpty {
                let api = api
                var paths: [JSON] = []
                for photo in draft.photos { paths.append(.string(try await Upload.image(photo.data, with: api))) }
                body["image_paths"] = .array(paths)
            }

            if let recording = draft.recording {
                body["audio_path"] = .string(try await Upload.audio(recording.url, with: api))
                body["audio_duration"] = .int(Int(recording.duration * 1000))
            }

            let receipt: Receipt = try await api.send("POST", "home/messages", body)
            exists = true
            drafts[key] = nil

            update(key) { message in
                message.remoteID = receipt.message.id
                message.status = .completed
            }
            update("answer-\(key)") { answer in
                answer.remoteID = receipt.reply.id
                let content = receipt.reply.content ?? ""
                let pieces = early.removeValue(forKey: receipt.reply.id) ?? ""
                let best = [answer.text, content, pieces].max { $0.utf16.count < $1.utf16.count } ?? ""
                if best != answer.text { answer.text = best }
            }
            if receipt.reply.status != "pending" { apply(receipt.reply) }
            onActivity?()
            follow()
        } catch {
            messages.removeAll { $0.id == "answer-\(key)" }
            update(key) { $0.status = .failed; $0.error = error.localizedDescription }
        }
        save()
    }

    private nonisolated struct Piece: Decodable { let id: Int; let offset: Int; let delta: String; let activity: String? }

    private func receive(_ message: Realtime.Message) {
        switch message.event {
        case "home.message.streamed":
            guard let piece = try? JSONDecoder().decode(Piece.self, from: message.data) else { return }
            take(piece)
        case "home.message":
            guard let fresh = try? API.decoder.decode(HomeMessage.self, from: message.data), fresh.chatId == id else { return }
            if fresh.truncated == true {
                Task { await refetch(fresh.id) }
            } else {
                apply(fresh)
            }
        case "home.chat":
            if let chat = try? API.decoder.decode(ChatSummary.self, from: message.data), chat.id == id { title = chat.title }
        default: break
        }
    }

    private func take(_ piece: Piece) {
        guard let index = messages.lastIndex(where: { $0.remoteID == piece.id }) else {
            if messages.last?.isWorking == true { early[piece.id] = Self.join(early[piece.id] ?? "", piece.delta, at: piece.offset) }
            return
        }
        guard messages[index].isWorking else { return }
        lastPiece = .now

        if let joined = Self.join(messages[index].text, piece.delta, at: piece.offset) {
            if joined != messages[index].text { messages[index].text = joined }
            messages[index].activity = piece.activity
        } else {
            Task { await refetch(piece.id) }
        }
    }

    /// Adds a piece where it belongs. Nil when something before it is missing.
    nonisolated static func join(_ text: String, _ delta: String, at offset: Int) -> String? {
        let units = text.utf16
        guard offset <= units.count else { return nil }
        guard offset + delta.utf16.count > units.count else { return text }
        guard let start = units.index(units.startIndex, offsetBy: offset).samePosition(in: text) else { return nil }
        return String(text[..<start]) + delta
    }

    private func refetch(_ remoteID: Int) async {
        guard let fresh: HomeMessage = try? await api.get("home/messages/\(remoteID)") else { return }
        apply(fresh)
    }

    private func apply(_ fresh: HomeMessage) {
        guard let index = messages.lastIndex(where: { $0.remoteID == fresh.id || ($0.role == .user && $0.id == fresh.clientKey) }) else {
            // Said from somewhere else, such as Telegram.
            if exists, !messages.contains(where: { $0.status == .sending }) { messages.append(fresh.chatMessage) }
            return
        }

        var updated = fresh.chatMessage
        let current = messages[index]
        updated.id = current.id
        // The saved text trails what was already streamed.
        if updated.isWorking, updated.text.utf16.count < current.text.utf16.count { updated.parts = current.parts }
        // Keep showing the photo from memory instead of downloading it again.
        if !current.pictures.isEmpty, current.pictures.count == updated.pictures.count {
            for position in updated.pictures.indices { updated.pictures[position].local = current.pictures[position].local }
        }
        if updated != current { messages[index] = updated }
        if !updated.isWorking { save() }
    }

    private func merge(_ fresh: [ChatMessage]) {
        let unsent = messages.filter { $0.remoteID == nil }
        let known = Dictionary(messages.compactMap { message in message.remoteID.map { ($0, message) } }) { $1 }
        let merged = fresh.map { message -> ChatMessage in
            guard let current = message.remoteID.flatMap({ known[$0] }) else { return message }
            var message = message
            message.id = current.id
            if message.pictures.count == current.pictures.count {
                for position in message.pictures.indices { message.pictures[position].local = current.pictures[position].local }
            }
            if message.isWorking, message.text.utf16.count < current.text.utf16.count { message.parts = current.parts }
            return message
        }
        let oldest = merged.compactMap(\.remoteID).min() ?? .max
        let older = messages.filter { ($0.remoteID ?? .max) < oldest }
        let result = older + merged + unsent.filter { $0.status == .failed || $0.isWorking }
        if result != messages { messages = result }
    }

    /// Asks for the answer while the live connection is silent.
    private func follow() {
        follower?.cancel()
        guard messages.contains(where: { $0.role == .assistant && $0.status == .pending }) else { return }
        follower = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let waiting = self.messages.filter { $0.role == .assistant && $0.status == .pending }.compactMap(\.remoteID)
                guard !waiting.isEmpty else { return }
                if self.realtime.isConnected, self.lastPiece.timeIntervalSinceNow > -4 { continue }
                for remoteID in waiting { await self.refetch(remoteID) }
            }
        }
    }

    private func save() {
        guard exists else { return }
        let finished = messages.filter { $0.remoteID != nil && !$0.isWorking }.suffix(60).map { message in
            var message = message
            if message.pictures.contains(where: { $0.url != nil }) {
                for position in message.pictures.indices { message.pictures[position].local = nil }
            }
            return message
        }
        cache.write(Array(finished), "chat-\(id)")
    }
}
