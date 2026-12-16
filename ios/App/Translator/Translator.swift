import AVFoundation
import SwiftUI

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

struct TranslatorScreen: View {
    @State private var store: TranslatorStore
    @State private var isShowingHistory = false
    @State private var copied = false
    @State private var voice = AVSpeechSynthesizer()
    @FocusState private var isWriting: Bool

    init(api: API, cacheName: String) { _store = State(initialValue: TranslatorStore(api: api, cacheName: cacheName)) }

    private let adjustments = ["Más formal", "Más casual", "Más corto", "Otra versión"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    source
                    switch store.phase {
                    case .writing: EmptyView()
                    case .working: HStack { ProgressView(); Text("Traduciendo").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 120).card()
                    case let .failed(message):
                        VStack(spacing: 12) {
                            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                            Button("Reintentar") { store.translate() }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120).card()
                    case .done: answer
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24).animation(.snappy, value: store.phase)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Traductor")
            .toolbar {
                CloseAppButton()
                ToolbarItem(placement: .topBarTrailing) { Button("Historial", systemImage: "clock.arrow.circlepath") { isShowingHistory = true } }
            }
            .sheet(isPresented: $isShowingHistory) { TranslationHistory(store: store).tint(.indigo) }
        }
        .task { await store.refresh() }
        .onAppear { if store.phase == .writing { isWriting = true } }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Español o inglés").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !store.input.isEmpty { Button("Borrar", systemImage: "xmark.circle.fill") { store.clear(); isWriting = true }.labelStyle(.iconOnly).font(.title3).foregroundStyle(.tertiary).frame(width: 44, height: 32) }
            }
            TextField("Escribe o pega un texto", text: $store.input, axis: .vertical).font(.title3).lineLimit(3 ... 12).focused($isWriting)
            HStack {
                if store.input.isEmpty { PasteButton(payloadType: String.self) { text in Task { @MainActor in store.input = text.first ?? "" } }.buttonBorderShape(.capsule).labelStyle(.titleAndIcon) }
                Spacer()
                Button { isWriting = false; store.translate() } label: { Text("Traducir").font(.headline).frame(minHeight: 30).padding(.horizontal, 8) }
                    .buttonStyle(.glassProminent).disabled(store.input.trimmed.isEmpty || store.phase == .working)
            }
        }
        .card(padding: 18)
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Inglés").font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
            Text(store.result).font(.title3.weight(.medium)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).environment(\.locale, .init(identifier: "en_US"))
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = store.result
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                } label: { Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc").frame(minHeight: 28).contentTransition(.symbolEffect(.replace)) }
                    .buttonStyle(.borderedProminent)
                Button("Escuchar", systemImage: "speaker.wave.2") { speak() }.labelStyle(.iconOnly).frame(minHeight: 28).buttonStyle(.bordered)
                ShareLink(item: store.result).labelStyle(.iconOnly).frame(minHeight: 28).buttonStyle(.bordered)
            }
            .buttonBorderShape(.capsule)
            .sensoryFeedback(.success, trigger: copied) { _, now in now }

            Divider()
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(adjustments, id: \.self) { text in Button(text) { store.adjust(text) }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline) } }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()

            if let advice = store.advice {
                Divider()
                Label("Para la próxima", systemImage: "lightbulb").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                MarkdownText(text: advice)
            }
        }
        .card(padding: 18)
    }

    private func speak() {
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate); return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        let utterance = AVSpeechUtterance(string: store.result)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(utterance)
    }
}

private struct TranslationHistory: View {
    let store: TranslatorStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.history) { item in
                    Button { store.open(item); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title ?? "Traducción").lineLimit(2)
                            if let answer = item.lastMessage { Text(Translation.split(answer).text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Borrar", systemImage: "trash", role: .destructive) { Task { await store.delete(item) } } }
                }
            }
            .listStyle(.plain)
            .overlay { if store.history.isEmpty { ContentUnavailableView("Aún no hay traducciones", systemImage: "character.bubble") } }
            .navigationTitle("Historial").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
        }
        .task { await store.refresh() }
    }
}
