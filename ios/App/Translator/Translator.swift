import AVFoundation
import SwiftUI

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
