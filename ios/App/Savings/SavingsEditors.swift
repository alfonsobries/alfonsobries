import SwiftUI

/// The frame every savings form shares: cancel, save and what went wrong.
private struct SavingsForm<Content: View>: View {
    let title: String
    let isValid: Bool
    let save: () async throws -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form { content() }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await submit() } }.disabled(!isValid || isSaving) }
                }
                .problem("No se pudo guardar", $problem)
        }
        .tint(SavingsColor.tint)
        .interactiveDismissDisabled(isSaving)
    }

    private func submit() async {
        isSaving = true
        defer { isSaving = false }
        do { try await save(); dismiss() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// Deletes after asking, and closes the form.
private struct DeleteButton: View {
    let title: String
    let question: String
    let delete: () async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isAsking = false
    @State private var problem: String?

    var body: some View {
        Button(title, role: .destructive) { isAsking = true }
            .frame(maxWidth: .infinity)
            .confirmationDialog(question, isPresented: $isAsking, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { Task { do { try await delete(); dismiss() } catch { problem = error.localizedDescription } } }
            }
            .problem("No se pudo borrar", $problem)
    }
}

struct AmountField: View {
    @Binding var text: String
    var label = "Monto"
    @ScaledMetric(relativeTo: .largeTitle) private var size = 50

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("$").font(.system(size: size * 0.6, weight: .semibold, design: .rounded)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("0", text: $text).keyboardType(.decimalPad).font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit().fixedSize().accessibilityLabel(label)
                .onChange(of: text) { _, new in text = Self.grouped(new) }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }

    static func text(_ amount: Double) -> String { amount.formatted(.number.locale(.init(identifier: "en_US")).precision(.fractionLength(0 ... 2))) }

    /// Puts the thousands commas in as it is typed.
    static func grouped(_ text: String) -> String {
        let parts = text.filter { $0.isASCII && $0.isNumber || $0 == "." }.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first else { return "" }
        let digits = Int(whole.prefix(9)).map { $0.formatted(.number.locale(.init(identifier: "en_US"))) } ?? ""
        return parts.count == 1 ? digits : "\(digits).\(parts[1].filter(\.isNumber).prefix(2))"
    }

    /// Commas group thousands in Mexico: "40,000" is forty thousand.
    static func parse(_ text: String) -> Double? { Double(text.filter { $0.isNumber || $0 == "." }).flatMap { $0 > 0 ? $0 : nil } }
}

struct SavingsEntryEditor: View {
    let store: SavingsStore
    let entry: Savings.Entry?
    @State private var isDeposit: Bool
    @State private var amount: String
    @State private var account: Int
    @State private var date: Date
    @State private var note: String
    @FocusState private var isTyping: Bool

    init(store: SavingsStore, entry: Savings.Entry?, account: Int?) {
        self.store = store
        self.entry = entry
        _isDeposit = State(initialValue: (entry?.amount ?? 1) > 0)
        _amount = State(initialValue: entry.map { AmountField.text(abs($0.amount)) } ?? "")
        _account = State(initialValue: entry?.accountId ?? account ?? store.myAccount?.id ?? 0)
        _date = State(initialValue: entry?.happenedOn.date ?? .now)
        _note = State(initialValue: entry?.note ?? "")
    }

    var body: some View {
        SavingsForm(title: entry == nil ? "Anotar" : "Movimiento", isValid: AmountField.parse(amount) != nil && store.account(account) != nil, save: save) {
            Section {
                Picker("Tipo", selection: $isDeposit) { Text("Ahorré").tag(true); Text("Saqué").tag(false) }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
                AmountField(text: $amount).focused($isTyping)
            }
            Section {
                Picker(isDeposit ? "Está en" : "Salió de", selection: $account) { ForEach(store.savings?.accounts ?? []) { Text($0.name).tag($0.id) } }
                DatePicker("Fecha", selection: $date, in: ...Date.now, displayedComponents: .date)
                TextField("Nota", text: $note, axis: .vertical).lineLimit(1 ... 3)
            }
            if let entry { Section { DeleteButton(title: "Borrar movimiento", question: "¿Borrar este movimiento?") { try await store.deleteEntry(entry.id) } } }
        }
        .onAppear { if entry == nil { isTyping = true } }
    }

    private func save() async throws {
        guard let value = AmountField.parse(amount) else { return }
        try await store.saveEntry(entry?.id, account: account, amount: isDeposit ? value : -value, note: note.orNil, on: Day(date))
    }
}

struct SavingsAccountEditor: View {
    let store: SavingsStore
    let account: Savings.Account?
    @State private var name: String
    @State private var owner: Person.Member?

    init(store: SavingsStore, account: Savings.Account?) {
        self.store = store
        self.account = account
        _name = State(initialValue: account?.name ?? "")
        _owner = State(initialValue: account == nil ? store.me : account?.member)
    }

    var body: some View {
        SavingsForm(title: account == nil ? "Cuenta nueva" : "Cuenta", isValid: name.orNil != nil) {
            try await store.saveAccount(account?.id, name: name.trimmed, owner: owner)
        } content: {
            Section { TextField("Nombre, como Nómina o Cetes", text: $name) }
            Section("De quién es") {
                Picker("De quién es", selection: $owner) {
                    ForEach(Person.Member.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                    Text("De los dos").tag(Person.Member?.none)
                }
                .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
            }
            if let account { Section { DeleteButton(title: "Borrar cuenta", question: "¿Borrar \(account.name)?") { try await store.deleteAccount(account.id) } } }
        }
    }
}

struct SavingsGoalEditor: View {
    let store: SavingsStore
    @State private var name: String
    @State private var total: String
    @State private var start: Date
    @State private var due: Date

    init(store: SavingsStore) {
        self.store = store
        let goal = store.savings?.goal
        _name = State(initialValue: goal?.name ?? "")
        _total = State(initialValue: goal.map { AmountField.text($0.total) } ?? "")
        _start = State(initialValue: goal?.startsOn.date ?? .now)
        _due = State(initialValue: goal?.dueOn.date ?? Calendar.current.date(byAdding: .year, value: 1, to: .now)!)
    }

    var body: some View {
        SavingsForm(title: "Meta", isValid: name.orNil != nil && AmountField.parse(total) != nil && Day(start) < Day(due)) {
            guard let total = AmountField.parse(total) else { return }
            try await store.saveGoal(.init(name: name.trimmed, total: total, startsOn: Day(start), dueOn: Day(due)))
        } content: {
            Section { AmountField(text: $total, label: "Costo total") } footer: { Text("Lo que cuesta en total, con lo que ya pagaron.").frame(maxWidth: .infinity) }
            Section {
                TextField("Para qué", text: $name)
                DatePicker("Empiezan", selection: $start, displayedComponents: .date)
                DatePicker("Fecha límite", selection: $due, in: start..., displayedComponents: .date)
            }
        }
    }
}
