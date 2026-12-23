import QuickLook
import SwiftUI

struct SavingsScreen: View {
    @Bindable var store: SavingsStore
    @State private var editing: Editing?
    @State private var opened: URL?
    @State private var opening: Int?
    @State private var isShowingAll = false

    enum Editing: Identifiable {
        case goal, newAccount, account(Savings.Account), newEntry(Int?), entry(Savings.Entry)
        var id: String {
            switch self {
            case .goal: "goal"
            case .newAccount: "account"
            case let .account(account): "account-\(account.id)"
            case .newEntry: "entry"
            case let .entry(entry): "entry-\(entry.id)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let savings = store.savings, let goal = savings.goal, let plan = savings.plan {
                    content(savings, goal, plan)
                } else if store.savings != nil {
                    welcome
                } else if let failure = store.failure {
                    FailureView(message: failure) { await store.refresh() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(store.savings?.goal?.name ?? "Ahorro")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                CloseAppButton()
                if store.savings?.goal != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Más", systemImage: "ellipsis") {
                            Button("Editar meta", systemImage: "flag") { editing = .goal }
                            Button("Agregar cuenta", systemImage: "plus.rectangle.on.rectangle") { editing = .newAccount }
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { item in
            switch item {
            case .goal: SavingsGoalEditor(store: store)
            case .newAccount: SavingsAccountEditor(store: store, account: nil)
            case let .account(account): SavingsAccountEditor(store: store, account: account)
            case let .newEntry(account): SavingsEntryEditor(store: store, entry: nil, account: account)
            case let .entry(entry): SavingsEntryEditor(store: store, entry: entry, account: nil)
            }
        }
        .quickLookPreview($opened)
        .problem("No se pudo", $store.problem)
        .task { await store.refresh() }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label { Text("¿Para qué ahorran?") } icon: { HomeModel(stage: 10).frame(height: 190) }
        } description: {
            Text("Pongan cuánto cuesta y para cuándo. Aquí verán cómo van los dos.")
        } actions: {
            Button("Poner la meta") { editing = .goal }.buttonStyle(.glassProminent).controlSize(.large)
        }
    }

    private func content(_ savings: Savings, _ goal: Savings.Goal, _ plan: Savings.Plan) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if store.failure != nil { StaleBanner() }
                hero(savings, plan)
                month(goal, plan)
                VStack(alignment: .leading, spacing: 14) {
                    title("Cómo van")
                    SavingsChart(savings: savings, goal: goal, plan: plan).frame(height: 190)
                    HStack(spacing: 18) {
                        Label { Text("Su ahorro") } icon: { Capsule().fill(SavingsColor.tint).frame(width: 16, height: 4) }
                        Label { Text("Plan parejo") } icon: { HStack(spacing: 3) { ForEach(0 ..< 3, id: \.self) { _ in Circle().frame(width: 3, height: 3) } }.foregroundStyle(.secondary) }
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
                .card()
                accounts(savings)
                if !savings.entries.isEmpty { movements(savings) }
                if !savings.payments.isEmpty || !savings.documents.isEmpty { payments(savings, plan) }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
        .safeAreaInset(edge: .bottom) {
            Button { editing = .newEntry(nil) } label: { Label("Anotar ahorro", systemImage: "plus").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                .buttonStyle(.glassProminent).padding(.horizontal, 24).padding(.bottom, 8)
        }
    }

    private func hero(_ savings: Savings, _ plan: Savings.Plan) -> some View {
        VStack(spacing: 14) {
            HomeModel(stage: savings.stage).padding(.horizontal, 6).padding(.bottom, -28)
            HStack(alignment: .firstTextBaseline) {
                Text(savings.progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: savings.progress))
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(plan.remaining > 0 ? "Faltan" : "Meta").font(.footnote).foregroundStyle(.secondary)
                    Text(plan.remaining > 0 ? Format.money(plan.remaining, cents: false) : "¡Lo lograron!").font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText(value: plan.remaining))
                }
            }
            .accessibilityElement(children: .combine)
            SavingsBar(savings: savings)
            VStack(spacing: 8) {
                if plan.paid > 0 { legend(SavingsColor.paid, "Ya pagado", plan.paid) }
                ForEach(savings.accounts) { legend(SavingsColor.of($0, in: savings.accounts), $0.name, $0.balance) }
            }
        }
        .card(padding: 18, radius: 28)
        .animation(.smooth, value: savings)
    }

    private func legend(_ color: Color, _ name: String, _ amount: Double) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name)
            Spacer()
            Text(Format.money(amount, cents: false)).fontWeight(.medium).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func month(_ goal: Savings.Goal, _ plan: Savings.Plan) -> some View {
        if plan.remaining > 0 {
            VStack(alignment: .leading, spacing: 12) {
                title(plan.hasStarted ? Format.month(.now) : "Desde \(Format.month(goal.startsOn.date).lowercased())")
                if plan.monthsLeft == 0 {
                    Text("La fecha ya pasó y faltan \(Format.money(plan.remaining, cents: false)). Pueden mover la meta desde el menú.")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Format.money(plan.monthly.rounded(.up), cents: false)).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                            Text("al mes entre los dos").foregroundStyle(.secondary)
                        }
                        Text("Así llegan a la meta el \(Self.long(goal.dueOn)).").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if plan.hasStarted {
                        VStack(alignment: .leading, spacing: 6) {
                            MonthBar(saved: plan.savedThisMonth, needed: plan.monthly)
                            Text(plan.savedThisMonth >= plan.monthly ? "Este mes ya cumplieron: llevan \(Format.money(plan.savedThisMonth, cents: false))." : "Este mes llevan \(Format.money(plan.savedThisMonth, cents: false)).").font(.subheadline)
                        }
                    }
                    if let outlook = Self.outlook(goal, plan) {
                        Divider()
                        Label(outlook.text, systemImage: outlook.isEnough ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.subheadline).symbolRenderingMode(.hierarchical).foregroundStyle(.primary)
                    }
                }
            }
            .card()
        }
    }

    /// Where they would end up by saving as they have.
    static func outlook(_ goal: Savings.Goal, _ plan: Savings.Plan) -> (text: String, isEnough: Bool)? {
        guard let pace = plan.pace, let projected = plan.projected else { return nil }
        let start = "Al paso que van, \(Format.money(pace, cents: false)) al mes, "
        // Rounding the instalments leaves a few cents either way.
        return projected >= plan.target - 1
            ? (start + "sí llegan.", true)
            : (start + "les faltarían \(Format.money((plan.target - projected).rounded(), cents: false)) ese día.", false)
    }

    private func accounts(_ savings: Savings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Cuentas")
            ForEach(savings.accounts) { account in
                HStack(spacing: 12) {
                    Button { editing = .account(account) } label: {
                        HStack(spacing: 12) {
                            Text(account.name.prefix(1).uppercased()).font(.headline).foregroundStyle(.white).frame(width: 38, height: 38).background(SavingsColor.of(account, in: savings.accounts).gradient, in: .circle).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.name).lineLimit(1)
                                Text(Format.money(account.balance)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityHint("Edita la cuenta")
                    Button("Anotar en \(account.name)", systemImage: "plus") { editing = .newEntry(account.id) }
                        .labelStyle(.iconOnly).fontWeight(.semibold).frame(width: 44, height: 44).background(Color(.tertiarySystemFill), in: .circle).buttonStyle(.pressable)
                }
                .frame(minHeight: 54)
            }
        }
        .card()
    }

    private func movements(_ savings: Savings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Movimientos")
            LazyVStack(spacing: 6) {
                ForEach(isShowingAll ? savings.entries : Array(savings.entries.prefix(5))) { entry in
                    Button { editing = .entry(entry) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.amount > 0 ? "arrow.down" : "arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(entry.amount > 0 ? .green : .orange)
                                .frame(width: 38, height: 38).background((entry.amount > 0 ? Color.green : .orange).opacity(0.15), in: .circle).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.note ?? (entry.amount > 0 ? "Ahorro" : "Retiro")).lineLimit(1)
                                Text([store.account(entry.accountId)?.name, Self.short(entry.happenedOn)].compactMap(\.self).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text((entry.amount > 0 ? "+" : "") + Format.money(entry.amount)).fontWeight(.semibold).monospacedDigit()
                        }
                        .frame(minHeight: 50).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            if savings.entries.count > 5 {
                Button(isShowingAll ? "Ver menos" : "Ver los \(savings.entries.count)") { withAnimation { isShowingAll.toggle() } }.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .card()
    }

    private func payments(_ savings: Savings, _ plan: Savings.Plan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                title("Ya pagado")
                Spacer()
                Text(Format.money(plan.paid, cents: false)).font(.headline).monospacedDigit()
            }
            ForEach(savings.payments) { payment in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(payment.name)
                            Text([Self.long(payment.paidOn), payment.method].compactMap(\.self).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Format.money(payment.amount)).fontWeight(.medium).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    if !payment.documents.isEmpty { documents(payment.documents) }
                }
            }
            if !savings.documents.isEmpty {
                Divider()
                documents(savings.documents)
            }
        }
        .card()
    }

    private func documents(_ items: [Savings.Document]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { ForEach(items) { chip($0) } }
            VStack(alignment: .leading, spacing: 8) { ForEach(items) { chip($0) } }
        }
    }

    private func chip(_ document: Savings.Document) -> some View {
        Button { Task { await open(document) } } label: {
            HStack(spacing: 6) {
                if opening == document.id { ProgressView().controlSize(.mini) } else { Image(systemName: document.mimeType == "application/pdf" ? "doc.text" : "photo") }
                Text(document.name).lineLimit(1)
            }
            .font(.footnote.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 36).background(Color(.tertiarySystemFill), in: .capsule).contentShape(.rect)
        }
        .buttonStyle(.pressable).disabled(opening != nil).accessibilityHint("Abre el archivo")
    }

    private func title(_ text: String) -> some View { Text(text).font(.headline).accessibilityAddTraits(.isHeader) }

    private func open(_ document: Savings.Document) async {
        opening = document.id
        defer { opening = nil }
        do { opened = try await store.download(document) } catch is CancellationError {} catch { store.problem = error.localizedDescription }
    }

    /// "1 dic", with the year only when it is another one.
    static func short(_ day: Day) -> String {
        let style = Date.FormatStyle(locale: Format.locale).day().month(.abbreviated)
        return day.date.formatted(Calendar.current.isDate(day.date, equalTo: .now, toGranularity: .year) ? style : style.year())
    }

    static func long(_ day: Day) -> String { day.date.formatted(Date.FormatStyle(locale: Format.locale).day().month(.wide).year()) }
}
