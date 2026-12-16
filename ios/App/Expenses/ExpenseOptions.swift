import SwiftUI

struct ExpenseOptionsScreen: View {
    @Bindable var store: ExpenseStore
    @State private var editing: Target?

    enum Target: Identifiable {
        case category(ExpenseCategory?), account(PaymentAccount?)
        var id: String { switch self { case let .category(item): "c\(item?.id ?? 0)"; case let .account(item): "a\(item?.id ?? 0)" } }
    }

    var body: some View {
        List {
            Section("Categorías") {
                ForEach(store.categories) { item in
                    row(item.emoji, item.name, nil) { editing = .category(item) }
                        .swipeActions { Button("Borrar", systemImage: "trash", role: .destructive) { attempt { try await store.deleteCategory(item) } } }
                }
                .onMove { store.moveCategories($0, $1) }
                Button("Agregar categoría", systemImage: "plus") { editing = .category(nil) }
            }
            Section("Cuentas") {
                ForEach(store.accounts) { item in
                    row(item.emoji, item.name, [item.kind.name, item.last4.map { "•••• \($0)" }, item.owner.flatMap(Person.Member.init)?.name].compactMap(\.self).joined(separator: " · ")) { editing = .account(item) }
                        .swipeActions { Button("Borrar", systemImage: "trash", role: .destructive) { attempt { try await store.deleteAccount(item) } } }
                }
                Button("Agregar cuenta", systemImage: "plus") { editing = .account(nil) }
            }
        }
        .navigationTitle("Categorías y cuentas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(item: $editing) { OptionEditor(store: store, target: $0) }
        .task { await store.loadOptions() }
    }

    private func row(_ emoji: String, _ name: String, _ detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(emoji).font(.title3).frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func attempt(_ action: @escaping () async throws -> Void) {
        Task { do { try await action() } catch { store.problem = error.localizedDescription } }
    }
}

private struct OptionEditor: View {
    let store: ExpenseStore
    let target: ExpenseOptionsScreen.Target
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "🏷️"
    @State private var kind = PaymentAccount.Kind.creditCard
    @State private var last4 = ""
    @State private var owner: String?
    @State private var problem: String?
    @State private var isSaving = false

    init(store: ExpenseStore, target: ExpenseOptionsScreen.Target) {
        self.store = store
        self.target = target
        switch target {
        case let .category(item):
            _name = State(initialValue: item?.name ?? "")
            _emoji = State(initialValue: item?.emoji ?? "🏷️")
        case let .account(item):
            _name = State(initialValue: item?.name ?? "")
            _emoji = State(initialValue: item?.emoji ?? "💳")
            _kind = State(initialValue: item?.kind ?? .creditCard)
            _last4 = State(initialValue: item?.last4 ?? "")
            _owner = State(initialValue: item?.owner)
        }
    }

    private var isAccount: Bool { if case .account = target { true } else { false } }
    private var isNew: Bool { switch target { case let .category(item): item == nil; case let .account(item): item == nil } }

    var body: some View {
        NavigationStack {
            Form {
                Section { EmojiField(emoji: $emoji).frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                Section { TextField("Nombre", text: $name) }
                if isAccount {
                    Section {
                        Picker("Tipo", selection: $kind) { ForEach(PaymentAccount.Kind.allCases, id: \.self) { Text($0.name).tag($0) } }
                        if kind == .creditCard || kind == .debitCard {
                            TextField("Últimos 4 dígitos", text: $last4).keyboardType(.numberPad).onChange(of: last4) { _, text in last4 = String(text.filter(\.isNumber).prefix(4)) }
                        }
                        Picker("De quién", selection: $owner) {
                            Text("De los dos").tag(String?.none)
                            ForEach(Person.Member.allCases, id: \.self) { Text($0.name).tag(Optional($0.rawValue)) }
                        }
                    }
                }
            }
            .navigationTitle(isAccount ? (isNew ? "Cuenta nueva" : "Cuenta") : (isNew ? "Categoría nueva" : "Categoría"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(name.trimmed.isEmpty || isSaving || (!last4.isEmpty && last4.count != 4)) }
            }
            .problem("No se pudo guardar", $problem)
        }
        .tint(.green)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            switch target {
            case let .category(item): try await store.saveCategory(item, name: name.trimmed, emoji: emoji)
            case let .account(item):
                try await store.saveAccount(item, ["name": .string(name.trimmed), "emoji": .string(emoji), "kind": .string(kind.rawValue), "last4": JSON(last4.orNil), "owner": JSON(owner)])
            }
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
