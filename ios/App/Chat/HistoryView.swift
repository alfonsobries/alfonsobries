import SwiftUI

struct HistoryView: View {
    let store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(Machine.self) private var machine
    @State private var list: ChatStore.Mode
    @State private var search = ""
    @State private var renaming: Target?
    @State private var newTitle = ""
    @State private var problem: String?
    @State private var editing: EditMode = .inactive
    @State private var chosen: Set<String> = []
    @State private var isConfirming = false
    @State private var isDeleting = false

    enum Target: Identifiable {
        case chat(ChatSummary), session(MachineSession)
        var id: String { switch self { case let .chat(chat): chat.id; case let .session(session): session.id } }
    }

    init(store: ChatStore) {
        self.store = store
        _list = State(initialValue: store.mode)
    }

    var body: some View {
        NavigationStack {
            List(selection: $chosen) {
                if list == .assistant { chats } else { sessions }
            }
            .listStyle(.plain)
            .environment(\.editMode, $editing)
            .disabled(isDeleting)
            .overlay { empty }
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar")
            .safeAreaInset(edge: .top) {
                if machine.isPaired {
                    Picker("Lista", selection: $list) {
                        Text("Asistente").tag(ChatStore.Mode.assistant)
                        Text(machine.pairing?.name ?? "Mi Mac").tag(ChatStore.Mode.machine)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .disabled(editing.isEditing)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } }
                if editing.isEditing {
                    ToolbarItem(placement: .primaryAction) { Button("Listo") { stopChoosing() }.disabled(isDeleting) }
                    ToolbarItemGroup(placement: .bottomBar) { cleaning }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Elegir varios", systemImage: "checklist") { withAnimation { editing = .active } }.disabled(ages.isEmpty)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Chat nuevo", systemImage: "square.and.pencil") {
                            store.startNew(list)
                            dismiss()
                        }
                    }
                }
            }
        }
        .task(id: "\(list)\(search)") {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            if list == .assistant { await store.refresh(search: search) } else { await machine.refresh(); await machine.refreshSessions(search: search) }
        }
        .onDisappear { if !search.isEmpty { Task { await store.refresh() } } }
        .alert("Nombre del chat", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { target in
            TextField("Nombre", text: $newTitle)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { rename(target) }.disabled(newTitle.trimmed.isEmpty)
        }
        .problem("No se pudo guardar", $problem)
    }

    /// When each chat on the list was last used. The one with the expenses from
    /// Telegram never counts as old.
    private var ages: [String: Date] {
        if list == .machine { return Dictionary(machine.sessions.map { ($0.id, $0.updated) }) { $1 } }
        return Dictionary(store.chats.map { ($0.id, $0.isMain ? .now : $0.lastMessageAt ?? .now) }) { $1 }
    }

    nonisolated static func old(_ ages: [String: Date], now: Date = .now) -> Set<String> {
        let limit = now.addingTimeInterval(-30 * 24 * 60 * 60)
        return Set(ages.filter { $0.value < limit }.keys)
    }

    @ViewBuilder private var cleaning: some View {
        let old = Self.old(ages)
        Button("Más de 30 días") { chosen.formUnion(old) }
            .disabled(old.isEmpty || isDeleting)
            .accessibilityHint("Elige los chats que no usas hace más de 30 días")
        Spacer()
        Button(role: .destructive) { isConfirming = true } label: {
            if isDeleting { ProgressView() } else { Text(chosen.isEmpty ? "Borrar" : "Borrar \(chosen.count)").monospacedDigit() }
        }
        .tint(.red)
        .disabled(chosen.isEmpty || isDeleting)
        .confirmationDialog(chosen.count == 1 ? "¿Borrar 1 chat?" : "¿Borrar \(chosen.count) chats?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) { Task { await deleteChosen() } }
        } message: {
            Text(list == .machine ? "También se borran de OpenCode en tu Mac. Los archivos que hicieron se quedan." : "Los gastos que anotaste en ellos se quedan.")
        }
    }

    private func stopChoosing() {
        withAnimation { editing = .inactive }
        chosen = []
    }

    private func deleteChosen() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            for id in chosen {
                if let session = machine.sessions.first(where: { $0.id == id }), list == .machine {
                    try await delete(session)
                } else if let chat = store.chats.first(where: { $0.id == id }), list == .assistant {
                    try await store.delete(chat)
                }
                chosen.remove(id)
            }
            stopChoosing()
        } catch { problem = error.localizedDescription }
    }

    @ViewBuilder private var chats: some View {
        ForEach(grouped(store.chats) { $0.lastMessageAt ?? .distantPast }, id: \.0) { section, items in
            Section(section) {
                ForEach(items) { chat in
                    row(title: chat.title ?? "Chat", detail: chat.preview, isOpen: chat.id == store.thread.id) { store.open(chat) }
                        .swipeActions { deleteButton { try await store.delete(chat) }; renameButton(.chat(chat), chat.title) }
                        .contextMenu { renameButton(.chat(chat), chat.title); deleteButton { try await store.delete(chat) } }
                }
            }
        }
    }

    @ViewBuilder private var sessions: some View {
        ForEach(grouped(machine.sessions) { $0.updated }, id: \.0) { section, items in
            Section(section) {
                ForEach(items) { session in
                    row(title: session.title ?? "Chat", detail: session.folder, isOpen: session.id == (store.thread as? MachineThread)?.sessionID) { store.open(session) }
                        .swipeActions { deleteButton { try await delete(session) }; renameButton(.session(session), session.title) }
                        .contextMenu { renameButton(.session(session), session.title); deleteButton { try await delete(session) } }
                }
            }
        }
        if let cursor = machine.olderSessions {
            ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden).selectionDisabled()
                .task(id: cursor) { await machine.loadOlderSessions() }
        }
    }

    @ViewBuilder private var empty: some View {
        if list == .machine, machine.reach == .unreachable, machine.sessions.isEmpty {
            FailureView(message: "Tu Mac no responde. Revisa que esté despierta y con Tailscale.") { await machine.refresh(); await machine.refreshSessions() }
        } else if list == .assistant ? store.chats.isEmpty : machine.sessions.isEmpty {
            if !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if store.isLoading {
                ProgressView()
            } else if list == .assistant, let problem = store.problem {
                FailureView(message: problem) { await store.refresh() }
            } else {
                ContentUnavailableView("Aún no hay chats", systemImage: "bubble.left.and.bubble.right", description: Text("Lo que platiques aparecerá aquí."))
            }
        }
    }

    private func row(title: String, detail: String?, isOpen: Bool, action: @escaping () -> Void) -> some View {
        Button { action(); dismiss() } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(isOpen ? .semibold : .regular)).lineLimit(1)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func renameButton(_ target: Target, _ title: String?) -> some View {
        Button("Renombrar", systemImage: "pencil") { newTitle = title ?? ""; renaming = target }
    }

    private func deleteButton(_ action: @escaping () async throws -> Void) -> some View {
        Button("Borrar", systemImage: "trash", role: .destructive) {
            Task { do { try await action() } catch { problem = error.localizedDescription } }
        }
    }

    private func delete(_ session: MachineSession) async throws {
        try await machine.delete(session)
        if session.id == (store.thread as? MachineThread)?.sessionID { store.startNew(.machine) }
    }

    private func rename(_ target: Target) {
        let title = newTitle.trimmed
        Task {
            do {
                switch target {
                case let .chat(chat): try await store.rename(chat, to: title)
                case let .session(session): try await machine.rename(session, to: title)
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func grouped<Item>(_ items: [Item], by date: (Item) -> Date) -> [(String, [Item])] {
        var groups: [(String, [Item])] = []
        for item in items {
            let name = Self.section(for: date(item))
            if groups.last?.0 == name { groups[groups.count - 1].1.append(item) } else { groups.append((name, [item])) }
        }
        return groups
    }

    static func section(for date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case ...0: "Hoy"
        case 1: "Ayer"
        case 2 ... 7: "Últimos 7 días"
        case 8 ... 30: "Últimos 30 días"
        default: Format.month(date)
        }
    }
}
