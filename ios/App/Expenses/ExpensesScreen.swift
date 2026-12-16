import SwiftUI

struct CategoryPalette {
    private static let colors: [Color] = [.green, .blue, .orange, .purple, .pink, .teal, .yellow, .indigo, .red, .mint, .brown, .cyan]
    static func color(_ id: Int) -> Color { id == 0 ? .gray : colors[(id - 1) % colors.count] }
}

/// The month's spending split by category, in one line.
struct CategoryBar: View {
    let shares: [ExpenseSummary.CategoryShare]

    var body: some View {
        GeometryReader { proxy in
            let visible = shares.filter { $0.share > 0.005 }
            let width = proxy.size.width - CGFloat(max(0, visible.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(visible) { item in Rectangle().fill(CategoryPalette.color(item.id)).frame(width: max(2, width * item.share)) }
                Spacer(minLength: 0)
            }
        }
        .background(Color(.tertiarySystemFill))
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

struct ExpensesScreen: View {
    @Bindable var store: ExpenseStore
    @State private var editing: Editing?
    @State private var isShowingOptions = false
    @State private var removed: Expense?
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Editing: Identifiable {
        case new, expense(Expense)
        var id: Int { if case let .expense(expense) = self { expense.id } else { 0 } }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.failure != nil, !store.expenses.isEmpty { StaleBanner().listRowBackground(Color.clear).listRowSeparator(.hidden) }

                if store.filter.search.isEmpty {
                    Section { overview }
                }

                ForEach(store.days, id: \.day) { day, expenses in
                    Section {
                        ForEach(expenses) { expense in
                            Button { editing = .expense(expense) } label: { ExpenseRow(expense: expense) }
                                .buttonStyle(.plain)
                                .swipeActions { Button("Borrar", systemImage: "trash", role: .destructive) { remove(expense) } }
                        }
                    } header: {
                        HStack {
                            Text(Format.day(day))
                            Spacer()
                            Text(Format.money(expenses.filter { $0.currency == "MXN" }.reduce(0) { $0 + $1.amount }, cents: false)).monospacedDigit()
                        }
                        .font(.subheadline.weight(.medium))
                        .textCase(nil)
                    }
                }

                if store.hasMore { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).task(id: store.expenses.count) { await store.loadMore() } }
            }
            .listSectionSpacing(18)
            .overlay { empty }
            .navigationTitle("Gastos")
            .searchable(text: $store.filter.search, prompt: "Buscar gasto")
            .toolbar {
                CloseAppButton()
                ToolbarItem(placement: .topBarTrailing) { filters }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { Button("Nuevo gasto", systemImage: "plus") { editing = .new } }
            }
            .refreshable { await store.refresh(); await store.loadOptions() }
            .navigationDestination(isPresented: $isShowingOptions) { ExpenseOptionsScreen(store: store) }
        }
        .sheet(item: $editing) { item in
            if case let .expense(expense) = item { ExpenseEditor(expense: expense) } else { ExpenseEditor(expense: nil) }
        }
        .safeAreaInset(edge: .bottom) {
            if let removed {
                HStack {
                    Text("Borraste \(removed.description)").lineLimit(1)
                    Spacer()
                    Button("Deshacer") { Task { await store.restore(removed) }; self.removed = nil }.fontWeight(.semibold)
                }
                .font(.subheadline).padding(.horizontal, 20).frame(minHeight: 50).glassEffect().padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: removed.id) { try? await Task.sleep(for: .seconds(6)); withAnimation { self.removed = nil } }
            }
        }
        .problem("No se pudo guardar", $store.problem)
        .task { await store.loadOptions(); await store.refresh() }
        .task(id: store.filter) {
            if !store.filter.search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { await store.refresh() }
        }
        .onDisappear { if !store.filter.isEmpty { store.filter = .init() ; Task { await store.refresh() } } }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                arrow("chevron.left", "Mes anterior") { store.move(by: -1) }
                Spacer()
                Text(Format.month(store.month)).font(.headline).multilineTextAlignment(.center)
                Spacer()
                arrow("chevron.right", "Mes siguiente") { store.move(by: 1) }.disabled(store.isCurrentMonth)
            }

            VStack(spacing: 4) {
                Text(Format.money(store.summary?.total ?? 0, cents: false))
                    .font(.system(size: 46, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: store.summary?.total ?? 0)).redacted(reason: store.summary == nil ? .placeholder : [])
                if let comparison { Text(comparison).multilineTextAlignment(.center).font(.subheadline).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)

            if let summary = store.summary, summary.total > 0 {
                CategoryBar(shares: summary.byCategory).frame(height: 14)
                VStack(spacing: 2) {
                    ForEach(summary.byCategory.prefix(5)) { item in
                        Button { withAnimation { store.filter.category = store.filter.category == item.category?.id ? nil : item.category?.id } } label: {
                            HStack(spacing: 10) {
                                Circle().fill(CategoryPalette.color(item.id)).frame(width: 9, height: 9)
                                Text(item.category?.name ?? "Sin categoría").lineLimit(1)
                                Spacer()
                                if !typeSize.isAccessibilitySize { Text(item.share.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary) }
                                Text(Format.money(item.total, cents: false)).fontWeight(.medium).fixedSize().frame(minWidth: 72, alignment: .trailing)
                            }
                            .font(.subheadline).monospacedDigit().frame(minHeight: 34).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if summary.byPerson.count > 1 {
                    HStack(spacing: 10) {
                        ForEach(summary.byPerson) { person in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name).font(.footnote).foregroundStyle(.secondary)
                                Text(Format.money(person.total, cents: false)).font(.subheadline.weight(.semibold)).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color(.tertiarySystemFill).opacity(0.6), in: .rect(cornerRadius: 14))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .animation(.snappy, value: store.summary)
    }

    private var comparison: String? {
        guard let summary = store.summary, summary.previousTotal > 0, store.filter.isEmpty else { return nil }
        // Half a month against a whole one says nothing.
        if store.isCurrentMonth { return "El mes pasado fueron \(Format.money(summary.previousTotal, cents: false))" }
        let change = (summary.total - summary.previousTotal) / summary.previousTotal
        return "\(abs(change).formatted(.percent.precision(.fractionLength(0)))) \(change < 0 ? "menos" : "más") que el mes anterior"
    }

    private func arrow(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(label, systemImage: icon, action: action).labelStyle(.iconOnly).font(.body.weight(.semibold)).frame(width: 44, height: 36).contentShape(.rect).buttonStyle(.borderless)
    }

    private var filters: some View {
        Menu("Más", systemImage: store.filter.category == nil && store.filter.payer == nil && store.filter.account == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
            Picker("Quién pagó", selection: $store.filter.payer) {
                Text("Los dos").tag(Person.Member?.none)
                ForEach(Person.Member.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            Picker("Categoría", selection: $store.filter.category) {
                Text("Todas").tag(Int?.none)
                ForEach(store.categories) { Text("\($0.emoji) \($0.name)").tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
            Picker("Cuenta", selection: $store.filter.account) {
                Text("Todas").tag(Int?.none)
                ForEach(store.accounts) { Text("\($0.emoji) \($0.name)").tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
            Divider()
            Button("Categorías y cuentas", systemImage: "slider.horizontal.3") { isShowingOptions = true }
        }
    }

    @ViewBuilder private var empty: some View {
        if store.expenses.isEmpty {
            if let failure = store.failure {
                FailureView(message: failure) { await store.refresh() }.background(Color(.systemGroupedBackground))
            } else if !store.isLoading {
                if !store.filter.search.isEmpty {
                    ContentUnavailableView.search(text: store.filter.search)
                } else {
                    VStack(spacing: 6) {
                        Text("Nada en \(Format.month(store.month).lowercased())").font(.headline)
                        Text("Agrégalo con + o dile al chat: \"gasté 50 en un café\".").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(40).padding(.top, 160).allowsHitTesting(false)
                }
            }
        }
    }

    private func remove(_ expense: Expense) {
        Task {
            do { try await store.delete(expense); withAnimation { removed = expense } } catch { store.problem = error.localizedDescription }
        }
    }
}

private struct ExpenseRow: View {
    let expense: Expense

    var body: some View {
        HStack(spacing: 12) {
            Text(expense.emoji ?? "💸").font(.title3).frame(width: 40, height: 40).background(CategoryPalette.color(expense.category?.id ?? 0).opacity(0.16), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.description).lineLimit(1)
                Text([expense.payer?.name, expense.account?.name].compactMap(\.self).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Format.money(expense.amount, expense.currency)).fontWeight(.semibold).monospacedDigit()
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
