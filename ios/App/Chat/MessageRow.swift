import SwiftUI

struct MessageRow: View, Equatable {
    let message: ChatMessage
    let isLast: Bool
    let retry: () -> Void

    nonisolated static func == (one: Self, other: Self) -> Bool { one.message == other.message && one.isLast == other.isLast }

    var body: some View {
        switch message.role {
        case .user: UserMessage(message: message, retry: retry)
        case .assistant: AssistantMessage(message: message, isLast: isLast, retry: retry)
        case .summary: SummaryMark(message: message)
        }
    }
}

/// From here on the model works with a summary of what is above, which stays
/// readable.
private struct SummaryMark: View {
    let message: ChatMessage
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if message.isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Resumiendo lo anterior")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityElement(children: .combine)
            } else {
                Button { withAnimation(.snappy) { isOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("Lo anterior se resumió")
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Muestra lo que el modelo recuerda de lo de arriba")
                if isOpen { MarkdownText(text: message.text).padding(.bottom, 14) }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct UserMessage: View {
    let message: ChatMessage
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !message.pictures.isEmpty { PictureRow(pictures: message.pictures) }
            if let files = message.files { FileCards(files: files, alignment: .trailing) }
            if let audio = message.audio { AudioNote(audio: audio) }
            if !message.text.isEmpty {
                Text(message.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
                    .contextMenu { Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text } }
            }
            if message.status == .failed {
                Button(action: retry) { Label("No se envió. Toca para reintentar", systemImage: "exclamationmark.arrow.circlepath") }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .accessibilityHint(message.error ?? "")
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }
}

private struct AssistantMessage: View {
    let message: ChatMessage
    let isLast: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(message.parts.enumerated()), id: \.offset) { index, part in
                switch part {
                case let .text(text): MarkdownText(text: text, isStreaming: message.isWorking && index == message.parts.count - 1).equatable()
                case let .reasoning(text): ReasoningBlock(text: text, isThinking: message.isWorking && index == message.parts.count - 1).equatable()
                case let .tool(run): ToolBlock(run: run).equatable()
                }
            }

            if let files = message.files { FileCards(files: files) }
            if !message.expenses.isEmpty { ExpenseCards(expenses: message.expenses) }
            if message.isWorking, isWaiting { Thinking(activity: message.activity) }

            if message.status == .failed {
                HStack(alignment: .firstTextBaseline) {
                    Label(message.error?.hasSpanish ?? "No pude responder.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Spacer()
                    if isLast, message.expenses.isEmpty { Button("Reintentar", action: retry).buttonStyle(.bordered).buttonBorderShape(.capsule) }
                }
                .font(.subheadline)
            } else if !message.isWorking, !message.text.isEmpty {
                MessageActions(text: message.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Nothing on screen says it is alive: no text yet, or a tool just finished.
    private var isWaiting: Bool {
        guard message.activity == nil else { return true }
        return switch message.parts.last {
        case .none: true
        case let .tool(run): run.state != .running
        case let .text(text): text.isEmpty
        case .reasoning: false
        }
    }
}

private extension String {
    /// Errors written by us are in Spanish sentences; anything else is a
    /// provider's message that means nothing to the person.
    var hasSpanish: String? { hasSuffix(".") && contains("Mac") ? self : nil }
}

private struct MessageActions: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 4) {
            Button("Copiar", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = text
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
            }
            .contentTransition(.symbolEffect(.replace))
            ShareLink(item: text) { Label("Compartir", systemImage: "square.and.arrow.up") }
        }
        .buttonStyle(ActionStyle())
        .padding(.leading, -12)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
    }

    private struct ActionStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 36)
                .contentShape(.rect)
                .opacity(configuration.isPressed ? 0.4 : 1)
        }
    }
}

struct Thinking: View {
    let activity: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDim = false

    private var label: String {
        switch activity {
        case "model": "Prendiendo el modelo"
        case "upload": "Mandando a tu Mac"
        case "voice": "Escuchando tu nota"
        case "web_search": "Buscando en la web"
        case "record_expenses": "Anotando el gasto"
        case "update_expense", "delete_expense": "Corrigiendo el gasto"
        case "find_expenses", "summarize_spending": "Revisando los gastos"
        default: "Pensando"
        }
    }

    var body: some View {
        Text(label)
            .foregroundStyle(.secondary)
            .opacity(isDim ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { isDim = true }
            }
    }
}

private struct ReasoningBlock: View, Equatable {
    let text: String
    let isThinking: Bool
    @State private var isOpen = false

    nonisolated static func == (one: Self, other: Self) -> Bool { one.isThinking == other.isThinking && one.text == other.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { isOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    if isThinking { Thinking(activity: nil) } else { Text("Lo que pensó").foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .frame(minHeight: 32)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isOpen {
                Text(text.trimmed)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
            }
        }
    }
}

private struct ToolBlock: View, Equatable {
    let run: ChatMessage.ToolRun
    @State private var isOpen = false

    nonisolated static func == (one: Self, other: Self) -> Bool { one.run == other.run }

    private var title: String {
        switch run.name {
        case "shell", "bash": "Terminal"
        case "read": "Leer"
        case "write": "Escribir"
        case "edit", "patch", "apply_patch": "Editar"
        case "glob", "grep", "list": "Buscar"
        case "webfetch", "websearch": "Web"
        case "": "Herramienta"
        default: run.name.capitalizedFirst
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy) { isOpen.toggle() } } label: {
                HStack(spacing: 10) {
                    icon.frame(width: 18)
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(run.input).font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isOpen {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text(run.input).textSelection(.enabled)
                    if !run.output.isEmpty {
                        Text(run.output.count > 6000 ? run.output.prefix(6000) + "…" : run.output[...]).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .font(.caption.monospaced())
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contextMenu { Button("Copiar resultado", systemImage: "doc.on.doc") { UIPasteboard.general.string = run.output } }
            }
        }
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        .accessibilityValue(run.state == .running ? "En curso" : run.state == .failed ? "Falló" : "Listo")
    }

    @ViewBuilder private var icon: some View {
        switch run.state {
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.green)
        case .failed: Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.red)
        }
    }
}

struct PictureRow: View {
    let pictures: [ChatMessage.Picture]
    @State private var shown: ChatMessage.Picture?

    var body: some View {
        let side: CGFloat = pictures.count == 1 ? 220 : 120
        HStack(spacing: 6) {
            ForEach(pictures.prefix(4)) { picture in
                Button { shown = picture } label: {
                    PictureView(picture: picture, side: side)
                        .frame(width: pictures.count > 2 ? 78 : side, height: pictures.count > 2 ? 78 : side)
                        .clipShape(.rect(cornerRadius: 18))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Foto")
            }
        }
        .fullScreenCover(item: $shown) { PictureViewer(picture: $0) }
    }
}

struct PictureView: View {
    let picture: ChatMessage.Picture
    var side: CGFloat = 220
    var contentMode: ContentMode = .fill
    @State private var local: UIImage?

    var body: some View {
        if picture.local != nil {
            ZStack {
                Color(.secondarySystemFill)
                if let local { Image(uiImage: local).resizable().aspectRatio(contentMode: contentMode) }
            }
            .task(id: picture.id) {
                guard let data = picture.local else { return }
                let side = side
                local = await Task.detached { ImageStore.decode(data, side: side) }.value
            }
        } else {
            RemoteImage(url: picture.url, side: side, contentMode: contentMode) {
                Color(.secondarySystemFill).overlay { Image(systemName: "photo").foregroundStyle(.tertiary) }
            }
        }
    }
}

struct PictureViewer: View {
    let picture: ChatMessage.Picture
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            PictureView(picture: picture, side: 1000, contentMode: .fit)
                .scaleEffect(max(1, scale * pinch))
                .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }.onEnded { scale = min(5, max(1, scale * $0.magnification)) })
                .onTapGesture(count: 2) { withAnimation(.snappy) { scale = scale > 1 ? 1 : 2.5 } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
