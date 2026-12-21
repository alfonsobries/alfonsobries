import AVFoundation
import SwiftUI

/// Type or paste, press Return, copy the answer.
struct TranslatorCard: View {
    @Bindable var store: TranslatorStore
    let openHistory: () -> Void
    @State private var copied = false
    @State private var isShowingAdvice = false
    @State private var voice = AVSpeechSynthesizer()

    private let adjustments = ["Más formal", "Más casual", "Más corto", "Otra versión"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("Traducir del español o inglés", text: $store.input, axis: .vertical).textFieldStyle(.plain).font(.title3).lineLimit(1 ... 6)
                    .onSubmit { store.translate() }
                if store.phase == .working {
                    ProgressView().controlSize(.small)
                } else if store.input.isEmpty {
                    Button("Historial", systemImage: "clock.arrow.circlepath", action: openHistory).labelStyle(.iconOnly).buttonStyle(.borderless)
                } else {
                    Button("Borrar", systemImage: "xmark.circle.fill") { store.clear() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    if store.phase == .writing { Button("Traducir", systemImage: "arrow.up.circle.fill") { store.translate() }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.indigo).font(.title3) }
                }
            }
            switch store.phase {
            case .writing, .working: EmptyView()
            case let .failed(message):
                HStack {
                    Text(message).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reintentar") { store.translate() }
                }
            case .done:
                Divider()
                Limited(text: store.result, font: .body.weight(.medium), height: 180)
                HStack {
                    Button(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc", action: copy).buttonStyle(.borderedProminent).tint(.indigo)
                    Button("Escuchar", systemImage: "speaker.wave.2", action: speak).labelStyle(.iconOnly)
                    Spacer()
                    if store.advice != nil { Button("Consejo", systemImage: "lightbulb") { isShowingAdvice.toggle() }.labelStyle(.iconOnly) }
                    Menu("Ajustar") { ForEach(adjustments, id: \.self) { text in Button(text) { store.adjust(text) } } }.fixedSize()
                }
                if isShowingAdvice, let advice = store.advice { Limited(text: advice, font: .subheadline, height: 140).foregroundStyle(.secondary) }
            }
        }
        .panelCard()
        .onChange(of: store.result) { copied = false; isShowingAdvice = false }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(store.result, forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
    }

    private func speak() {
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate); return }
        let utterance = AVSpeechUtterance(string: store.result)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(utterance)
    }
}

/// Text that takes what it needs and scrolls past a height.
private struct Limited: View {
    let text: String
    let font: Font
    let height: CGFloat

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxHeight: height)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var content: some View {
        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
            .font(font).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TranslationsPage: View {
    let store: TranslatorStore
    let back: () -> Void

    var body: some View {
        PageHeader(title: "Traducciones", back: back) {}
        if store.history.isEmpty {
            Text("Aún no hay traducciones.").foregroundStyle(.secondary).panelCard()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(store.history) { item in
                        Button { store.open(item); back() } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title ?? "Traducción").lineLimit(1)
                                if let answer = item.lastMessage { Text(Translation.split(answer).text).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 7).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Borrar", role: .destructive) { Task { await store.delete(item) } } }
                    }
                }
                .padding(.vertical, 5)
            }
            .frame(height: 340)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
        }
    }
}
