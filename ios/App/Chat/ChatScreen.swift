import SwiftUI

struct ChatScreen: View {
    @State private var store: ChatStore
    @State private var isShowingHistory = false
    @Environment(Session.self) private var session
    @Environment(Machine.self) private var machine
    @Environment(\.scenePhase) private var phase

    init(api: API, realtime: Realtime, person: Person) {
        _store = State(initialValue: ChatStore(api: api, realtime: realtime, person: person))
    }

    var body: some View {
        NavigationStack {
            ThreadView(thread: store.thread)
                .id(ObjectIdentifier(store.thread))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Chats", systemImage: "line.3.horizontal") { isShowingHistory = true }
                    }
                    ToolbarItem(placement: .principal) { ChatTitle(store: store) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Chat nuevo", systemImage: "square.and.pencil") { withAnimation { store.startNew() } }
                            .disabled(store.thread.isNew)
                    }
                }
        }
        .sheet(isPresented: $isShowingHistory) { HistoryView(store: store) }
        .task { if !machine.isPaired { await machine.refresh() } }
        .onChange(of: phase) { _, phase in
            guard phase == .active else { return }
            Task {
                await store.thread.open()
                if !machine.isPaired { await machine.refresh() }
            }
        }
        .onChange(of: store.thread.isResponding) { _, isResponding in
            // A name announced while the connection was down still has to show.
            if !isResponding, store.thread.title == nil { Task { try? await Task.sleep(for: .seconds(2)); await store.refresh() } }
        }
        .onChange(of: machine.isPaired) { _, isPaired in if !isPaired { store.leaveMachine() } }
    }
}

/// The chat's name, or for a new one the choice of who answers.
private struct ChatTitle: View {
    let store: ChatStore
    @Environment(Machine.self) private var machine

    var body: some View {
        if machine.isPaired, store.thread.isNew {
            Menu {
                Picker("Quién responde", selection: Binding { store.mode } set: { store.startNew($0) }) {
                    Label("Asistente", systemImage: "sparkles").tag(ChatStore.Mode.assistant)
                    Label(machine.pairing?.name ?? "Mi Mac", systemImage: "desktopcomputer").tag(ChatStore.Mode.machine)
                }
                if store.mode == .machine { ModelButton() }
            } label: {
                HStack(spacing: 5) {
                    Text(store.mode == .assistant ? "Asistente" : machine.pairing?.name ?? "Mi Mac").font(.headline)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .contentShape(.rect)
            }
            .accessibilityHint("Cambia entre el asistente y tu Mac")
        } else if let thread = store.thread as? MachineThread {
            Menu {
                Button("Resumir lo anterior", systemImage: "text.badge.checkmark", action: thread.summarize)
                    .disabled(thread.isResponding || thread.isSummarizing || thread.sessionID == nil)
                Divider()
                ModelButton().disabled(thread.isResponding || thread.isSummarizing)
            } label: { name.contentShape(.rect) }
                .foregroundStyle(.primary)
                .accessibilityHint("Resume el chat, y prende o apaga el modelo")
        } else {
            name
        }
    }

    private var name: some View {
        VStack(spacing: 0) {
            Text(store.thread.isNew ? "Asistente" : store.thread.title ?? "Chat").font(.headline).lineLimit(1)
            if let folder = (store.thread as? MachineThread)?.folder {
                Label(folder, systemImage: "desktopcomputer").labelStyle(.titleAndIcon).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: 210)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The same as `ai start` and `ai stop`, and `ai use` for the installed models.
private struct ModelButton: View {
    @Environment(Machine.self) private var machine

    var body: some View {
        let isOn = machine.model != .off
        let installed = machine.models.filter(\.installed)
        if installed.count > 1 {
            Picker(selection: Binding { machine.currentModel?.id ?? "" } set: { id in
                if let chosen = installed.first(where: { $0.id == id }) { Task { await machine.use(chosen) } }
            }) {
                ForEach(installed) { Text($0.name).tag($0.id) }
            } label: {
                Label("Modelo", systemImage: "cpu")
                Text(machine.currentModel?.name ?? "")
            }
            .pickerStyle(.menu)
            .disabled(machine.reach != .connected || machine.isSwitching)
        }
        Button(machine.isSwitching ? "Cambiando el modelo" : isOn ? "Apagar modelo" : "Prender modelo", systemImage: isOn ? "stop.circle" : "power") {
            Task { await machine.switchModel(on: !isOn) }
        }
        .disabled(machine.reach != .connected || machine.isSwitching)
    }
}

struct ThreadView: View {
    let thread: ChatThread
    @State private var draft = Draft()
    @State private var viewport: CGFloat = 0
    @State private var composerTop: CGFloat = .infinity
    @State private var isWriting = false
    @Environment(Session.self) private var session
    @Environment(Machine.self) private var machine

    var body: some View {
        @Bindable var machine = machine

        Group {
            switch thread.phase {
            case .loading: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message): FailureView(message: message) { await thread.open() }
            case .idle where thread.messages.isEmpty: welcome
            case .idle: Conversation(thread: thread, composerTop: composerTop)
            }
        }
        .contentShape(.rect)
        .onTapGesture { isWriting = false }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let machine = thread as? MachineThread { PermissionStack(thread: machine) }
                Composer(draft: $draft, isWriting: $isWriting, isResponding: thread.isResponding, acceptsAudio: thread.acceptsAudio, acceptsFiles: thread.acceptsFiles, send: send, stop: thread.stop)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composerTop = $0 }
        }
        .task { await thread.open() }
        .problem("Tu Mac", $machine.problem)
        .sensoryFeedback(trigger: thread.isResponding) { was, now in was && !now ? .impact(weight: .light) : nil }
    }

    private var welcome: some View {
        ScrollView {
            VStack {
                if thread is MachineThread {
                    MachineWelcome()
                } else {
                    AssistantWelcome(name: session.person?.firstName ?? "") { suggestion in
                        draft.text = suggestion
                        isWriting = true
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: viewport)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
    }

    private func send() {
        guard !draft.isEmpty, !thread.isResponding else { return }
        let sent = draft
        draft = Draft()
        isWriting = false
        thread.send(sent)
    }
}

/// Apart from the composer and holding only what changes how it looks, so
/// neither a letter nor a frame of scrolling goes through every message.
///
/// It draws the latest turns and adds older ones when asked. A lazy list
/// guesses the height of what it hasn't drawn, and with answers of dozens of
/// steps it guesses so badly that a chat opens on an empty screen.
private struct Conversation: View {
    let thread: ChatThread
    let composerTop: CGFloat
    @State private var first: String?
    @State private var viewport: CGFloat = 0
    @State private var isAwayFromEnd = false
    /// Until someone moves it, a chat stays at its end while its answers take
    /// their final height.
    @State private var isSettling = true
    /// While older ones come in, it moves down by what they take.
    @State private var isAddingAbove = false
    @State private var position = ScrollPosition()
    /// Where it was before they came.
    @State private var place: Extent?

    private struct Extent: Equatable {
        let height: CGFloat
        let top: CGFloat
    }

    /// Messages before the pinned question, and from it on: the second group
    /// is at least a screen tall, so the question can sit at the top while its
    /// answer grows below.
    var body: some View {
        let messages = thread.messages
        let start = first.flatMap { first in messages.firstIndex { $0.id == first } } ?? messages.startOfStretch(before: messages.count)
        let pinned = thread.pinned.flatMap { pinned in messages.firstIndex { $0.id == pinned } } ?? messages.count
        let split = max(start, pinned)

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if start > 0 || thread.hasOlder { older }

                    ForEach(messages[start ..< split]) { row($0) }

                    if split < messages.count {
                        VStack(alignment: .leading, spacing: 24) {
                            ForEach(messages[split...]) { row($0) }
                            end
                        }
                        .frame(maxWidth: .infinity, minHeight: max(0, viewport - 24), alignment: .top)
                        .id(Place.turn)
                    } else {
                        end
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(isSettling ? .bottom : nil, for: .sizeChanges)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Extent?.self) { [isAddingAbove] geometry in
                guard isAddingAbove else { return nil }
                return Extent(height: geometry.contentSize.height, top: geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { before, now in
                guard let now else { return }
                guard before != nil, let place else { return place = now }
                if now.height != before?.height { position.scrollTo(y: place.top + now.height - place.height) }
            }
            .onScrollPhaseChange { _, phase in
                if phase != .idle { isSettling = false }
                if phase == .tracking || phase == .interacting { isAddingAbove = false }
            }
            .scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            .onChange(of: messages.isEmpty ? nil : messages[start].id, initial: true) { _, shown in first = shown }
            .onChange(of: thread.pinned) {
                isSettling = false
                Task {
                    // The new turn has to exist before there is something to scroll to.
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(.smooth(duration: 0.45)) { proxy.scrollTo(Place.turn, anchor: .top) }
                    // While the keyboard leaves there isn't room to get there.
                    try? await Task.sleep(for: .milliseconds(480))
                    withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(Place.turn, anchor: .top) }
                }
            }
            .onChange(of: messages.last?.role == .summary && messages.last?.isWorking == true) { _, isSummarizing in
                if isSummarizing { withAnimation(.smooth) { proxy.scrollTo(Place.end, anchor: .bottom) } }
            }
            .overlay(alignment: .bottom) {
                if isAwayFromEnd {
                    Button("Ir al final", systemImage: "arrow.down") { withAnimation(.smooth) { proxy.scrollTo(Place.end, anchor: .bottom) } }
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(.bottom, 10)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: isAwayFromEnd)
        }
    }

    private enum Place { case turn, end }

    private var older: some View {
        Button { Task { await showOlder() } } label: {
            Group {
                if thread.isLoadingOlder { ProgressView() } else { Label("Ver anteriores", systemImage: "arrow.up") }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(thread.isLoadingOlder)
    }

    /// What was at the top stays there, with the older ones above.
    private func showOlder() async {
        guard let top = first else { return }
        if thread.messages.first?.id == top { await thread.loadOlder() }
        guard let index = thread.messages.firstIndex(where: { $0.id == top }), index > 0 else { return }
        let start = thread.messages.startOfStretch(before: index)
        let older = thread.messages[start ... index]
        await MarkdownText.prepare(older)
        isSettling = false
        isAddingAbove = true
        // It has to know the height from before.
        try? await Task.sleep(for: .milliseconds(30))
        first = older.first?.id
        // Tables and code take a moment to get their final height.
        try? await Task.sleep(for: .seconds(1.5))
        isAddingAbove = false
    }

    private var end: some View {
        Color.clear.frame(height: 1).id(Place.end)
            .onGeometryChange(for: Bool.self) { [composerTop] in $0.frame(in: .global).maxY > composerTop + 40 } action: { isAwayFromEnd = $0 }
    }

    private func row(_ message: ChatMessage) -> some View {
        MessageRow(message: message, isLast: message.id == thread.messages.last?.id) { thread.retry(message) }
            .equatable()
    }
}

private struct AssistantWelcome: View {
    let name: String
    let pick: (String) -> Void

    private let suggestions = [
        ("cart", "Anota un gasto", "Gasté "),
        ("chart.pie", "¿Cuánto llevamos este mes?", "¿Cuánto llevamos gastado este mes y en qué?"),
        ("fork.knife", "Ideas para cenar", "Dame ideas para cenar con lo que tengo: "),
        ("text.quote", "Ayúdame a escribir", "Ayúdame a escribir un mensaje para "),
    ]

    var body: some View {
        VStack(spacing: 28) {
            Text(name.isEmpty ? "¿En qué te ayudo?" : "\(name), ¿en qué te ayudo?")
                .font(.title.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 4) {
                ForEach(suggestions, id: \.1) { icon, title, text in
                    Button { pick(text) } label: {
                        HStack(spacing: 12) { Image(systemName: icon).foregroundStyle(.secondary).frame(minWidth: 26); Text(title).multilineTextAlignment(.leading) }
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .frame(maxWidth: 280)
        }
        .padding(24)
    }
}
