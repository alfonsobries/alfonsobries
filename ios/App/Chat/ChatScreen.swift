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
        } else if store.thread is MachineThread {
            Menu { ModelButton().disabled(store.thread.isResponding) } label: { name.contentShape(.rect) }
                .foregroundStyle(.primary)
                .accessibilityHint("Prende o apaga el modelo")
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
    @State private var endOfChat: CGFloat = 0
    @FocusState private var isWriting: Bool
    @Environment(Session.self) private var session
    @Environment(Machine.self) private var machine

    var body: some View {
        @Bindable var machine = machine

        Group {
            switch thread.phase {
            case .loading: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message): FailureView(message: message) { await thread.open() }
            case .idle where thread.messages.isEmpty: welcome
            case .idle: conversation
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
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { _, height in viewport = max(0, height) }
    }

    /// Messages before the pinned question, and from it on: the second group
    /// is at least a screen tall, so the question can sit at the top while its
    /// answer grows below.
    private var conversation: some View {
        let split = thread.pinned.flatMap { pinned in thread.messages.firstIndex { $0.id == pinned } } ?? thread.messages.count

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if thread.hasOlder {
                        ProgressView().frame(maxWidth: .infinity).task { await thread.loadOlder() }
                    }

                    ForEach(thread.messages[..<split]) { row($0) }

                    if split < thread.messages.count {
                        VStack(alignment: .leading, spacing: 24) {
                            ForEach(thread.messages[split...]) { row($0) }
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
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { _, height in viewport = max(0, height) }
            .onChange(of: thread.pinned) {
                Task {
                    // The new turn has to exist before there is something to scroll to.
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(.smooth(duration: 0.45)) { proxy.scrollTo(Place.turn, anchor: .top) }
                    // While the keyboard leaves there isn't room to get there.
                    try? await Task.sleep(for: .milliseconds(480))
                    withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(Place.turn, anchor: .top) }
                }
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

    private var isAwayFromEnd: Bool { endOfChat > composerTop + 40 }

    private var end: some View {
        Color.clear.frame(height: 1).id(Place.end)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { endOfChat = $0 }
            .onDisappear { endOfChat = .infinity }
    }

    private func row(_ message: ChatMessage) -> some View {
        MessageRow(message: message, isLast: message.id == thread.messages.last?.id) { thread.retry(message) }
            .equatable()
    }

    private func send() {
        guard !draft.isEmpty, !thread.isResponding else { return }
        let sent = draft
        draft = Draft()
        isWriting = false
        thread.send(sent)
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
