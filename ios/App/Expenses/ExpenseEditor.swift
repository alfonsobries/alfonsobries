import SwiftUI

struct ExpenseEditor: View {
    let expense: Expense?
    var onChange: (Expense) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var description: String
    @State private var emoji: String
    @State private var category: Int?
    @State private var account: Int?
    @State private var payer: Person.Member
    @State private var date: Date
    @State private var note: String
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var problem: String?
    @FocusState private var focus: Field?

    private enum Field { case amount, description, note }
    private var store: ExpenseStore? { .shared }

    init(expense: Expense?, onChange: @escaping (Expense) -> Void = { _ in }) {
        self.expense = expense
        self.onChange = onChange
        _amount = State(initialValue: expense.map { $0.amount.formatted(.number.grouping(.never).locale(.init(identifier: "en_US")).precision(.fractionLength(0 ... 2))) } ?? "")
        _description = State(initialValue: expense?.description ?? "")
        _emoji = State(initialValue: expense?.emoji ?? "")
        _category = State(initialValue: expense?.category?.id)
        _account = State(initialValue: expense?.account?.id)
        _payer = State(initialValue: expense?.payer ?? ExpenseStore.shared?.me ?? .alfonso)
        _date = State(initialValue: expense?.spentAt ?? .now)
        _note = State(initialValue: expense?.note ?? "")
    }

    static func parse(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }).flatMap { $0 > 0 ? $0 : nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("$").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                            TextField("0", text: $amount)
                                .keyboardType(.decimalPad).focused($focus, equals: .amount)
                                .font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit().fixedSize().accessibilityLabel("Monto")
                        }
                        .frame(maxWidth: .infinity)
                        if let currency = expense?.currency, currency != "MXN" { Text(currency).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("¿En qué?", text: $description).focused($focus, equals: .description).submitLabel(.done)
                    Picker("Categoría", selection: $category) {
                        Text("Ninguna").tag(Int?.none)
                        ForEach(options(store?.categories, expense?.category)) { Text("\($0.emoji) \($0.name)").tag(Optional($0.id)) }
                    }
                    Picker("Cuenta", selection: $account) {
                        Text("Ninguna").tag(Int?.none)
                        ForEach(options(store?.accounts, expense?.account)) { Text("\($0.emoji) \($0.name)").tag(Optional($0.id)) }
                    }
                    DatePicker("Fecha", selection: $date, in: ...Date.now.addingTimeInterval(86400), displayedComponents: [.date, .hourAndMinute])
                }

                Section("Quién pagó") {
                    Picker("Quién pagó", selection: $payer) { ForEach(Person.Member.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
                }

                Section { TextField("Nota", text: $note, axis: .vertical).lineLimit(1 ... 5).focused($focus, equals: .note) }

                if expense != nil {
                    Section { Button("Borrar gasto", role: .destructive) { isConfirmingDelete = true }.frame(maxWidth: .infinity) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(expense == nil ? "Nuevo gasto" : "Gasto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(!isValid || isSaving) }
            }
            .confirmationDialog("¿Borrar este gasto?", isPresented: $isConfirmingDelete, titleVisibility: .visible) { Button("Borrar", role: .destructive) { Task { await delete() } } }
            .problem("No se pudo guardar", $problem)
        }
        .tint(.green)
        .onAppear { if expense == nil { focus = .amount } }
        .task { if store?.categories.isEmpty ?? false { await store?.loadOptions() } }
        .interactiveDismissDisabled(isSaving)
    }

    private var isValid: Bool { Self.parse(amount) != nil && !description.trimmed.isEmpty }

    /// An archived choice isn't in the list any more but still has to show.
    private func options<Option: Identifiable>(_ list: [Option]?, _ current: Option?) -> [Option] where Option.ID == Int {
        let list = list ?? []
        guard let current, !list.contains(where: { $0.id == current.id }) else { return list }
        return list + [current]
    }

    private func save() async {
        guard let store, let value = Self.parse(amount) else { return }
        isSaving = true
        defer { isSaving = false }
        var body: [String: JSON] = [
            "amount": .double(value), "description": .string(description.trimmed), "category_id": JSON(category), "payment_account_id": JSON(account),
            "paid_by": .string(payer.rawValue), "spent_at": .string(date.iso), "note": JSON(note.orNil),
        ]
        // Its emoji came from what it said; a new description needs its own.
        if let expense, expense.description != description.trimmed { body["emoji"] = nil }
        do {
            onChange(try await store.save(expense, body))
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private func delete() async {
        guard let store, var expense else { return }
        do {
            try await store.delete(expense)
            expense.deleted = true
            onChange(expense)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
