import SwiftUI

/// The phone's home screen, in miniature. One page has the apps; the other,
/// what is worth a glance without opening anything. It comes back on the page
/// it was left on.
struct AppsScreen: View {
    enum Page: String, CaseIterable { case summary, apps }

    let api: API
    let person: Person

    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("apps.page") private var page = Page.apps
    @State private var climate: ClimateStore
    @State private var plugs: PlugStore
    @State private var boxes: BoxStore
    @State private var expenses: ExpenseStore
    @State private var savings: SavingsStore
    @State private var piggy: PiggyStore
    private let wallet: WalletStore
    @State private var vpn = VPNStore()
    @State private var scans = ScanStore()
    @State private var unlocks: UnlockInbox
    @State private var source = "icon"
    @State private var search = ""
    @Namespace private var namespace

    init(api: API, realtime: Realtime, person: Person, cache: DiskCache, wallet: WalletStore) {
        self.api = api
        self.person = person
        _climate = State(initialValue: ClimateStore(api: api, cache: cache))
        _plugs = State(initialValue: PlugStore(api: api, cache: cache))
        _boxes = State(initialValue: BoxStore(api: api, cache: cache))
        _expenses = State(initialValue: ExpenseStore(api: api, realtime: realtime, cache: cache, me: person.member ?? .alfonso))
        _savings = State(initialValue: SavingsStore(api: api, realtime: realtime, cache: cache, me: person.member ?? .alfonso))
        _piggy = State(initialValue: PiggyStore(api: api, realtime: realtime, cache: cache))
        self.wallet = wallet
        _unlocks = State(initialValue: UnlockInbox(api: api))
    }

    var body: some View {
        @Bindable var router = router

        NavigationStack {
            TabView(selection: $page) {
                ScrollView { summary }.refreshable {
                    async let documents: Void = wallet.refresh()
                    await refresh()
                    await documents
                }.tag(Page.summary)
                ScrollView { icons }.scrollBounceBehavior(.basedOnSize).tag(Page.apps)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .safeAreaInset(edge: .bottom) { dots }
            .overlay { if !search.trimmed.isEmpty { results } }
            .background { Wallpaper().ignoresSafeArea() }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar apps y documentos")
            .onSubmit(of: .search) { openFirst() }
            .navigationTitle(page == .summary ? "Resumen" : "Apps")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.isShowingSettings = true } label: { Text(person.firstName.prefix(1)).font(.headline) }.accessibilityLabel("Ajustes")
                }
            }
        }
        .fullScreenCover(item: $router.app) { app in
            screen(for: app)
                .tint(app.tint)
                .navigationTransition(.zoom(sourceID: "\(source)-\(app.id)", in: namespace))
        }
        .onChange(of: router.app) { _, app in if app == nil { source = "icon" } }
        .onChange(of: router.unlockRequestID) { _, id in if id == nil { Task { await unlocks.refresh() } } }
        .sensoryFeedback(.selection, trigger: page)
        .problem("No se pudo cambiar", $climate.problem)
        .task { await refresh() }
        .task(id: person.member) { AlfonsoShortcuts.updateAppShortcutParameters() }
        .onChange(of: phase) { _, phase in if phase == .active { Task { await refresh() } } }
    }

    private var summary: some View {
        VStack(spacing: 14) {
            UnlockInboxCard(inbox: unlocks)
            widget(.climate) { ClimateWidget(store: climate) }
            if !plugs.plugs.isEmpty { widget(.plugs) { PlugsWidget(store: plugs) } }
            if apps.contains(.vpn) { widget(.vpn) { VPNSummary(store: vpn) } }
            widget(.expenses) { ExpensesWidget(store: expenses) }
            widget(.savings) { SavingsWidget(store: savings) }
            if !wallet.expiring.isEmpty { widget(.wallet) { WalletWidget(store: wallet) } }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var icons: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 24) {
            ForEach(apps) { app in
                Button { open(app, from: "icon") } label: {
                    VStack(spacing: 7) {
                        AppIcon(app: app)
                            .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                            .matchedTransitionSource(id: "icon-\(app.id)", in: namespace) { $0.clipShape(.rect(cornerRadius: 15, style: .continuous)) }
                        Text(app.name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(Page.allCases, id: \.self) { item in
                Button { withAnimation(.smooth) { page = item } } label: {
                    Circle().fill(.primary.opacity(page == item ? 0.75 : 0.22)).frame(width: 7, height: 7).frame(width: 24, height: 36).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item == .summary ? "Resumen" : "Apps, página de iconos")
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .animation(.snappy, value: page)
    }

    private var apps: [MiniApp] { MiniApp.available(to: person.member) }

    private var foundApps: [MiniApp] { MiniApp.matching(search.trimmed, in: apps) }
    private var foundDocuments: [WalletDocument] { (wallet.documents ?? []).filter { document in search.split(separator: " ").allSatisfy { document.title.localizedStandardContains($0) } } }

    private var results: some View {
        List {
            ForEach(foundApps) { app in
                Button { open(app, from: "search") } label: {
                    HStack(spacing: 14) {
                        AppIcon(app: app, size: 40).matchedTransitionSource(id: "search-\(app.id)", in: namespace) { $0.clipShape(.rect(cornerRadius: 10, style: .continuous)) }
                        Text(app.name).font(.body.weight(.medium))
                    }
                }
            }
            if !foundDocuments.isEmpty {
                Section("Documentos") {
                    ForEach(foundDocuments) { document in
                        HStack(spacing: 14) {
                            Button { open(document) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: document.kind.symbol).foregroundStyle(.white).frame(width: 40, height: 40).background(document.kind.colors[0].gradient, in: .rect(cornerRadius: 10, style: .continuous))
                                    Text(document.title)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            if let value = document[document.mainField] { WalletCopyButton(label: "\(document.mainField.label.lowercasedFirst), \(document.title)", text: value, tint: .secondary) }
                        }
                    }
                }
            }
        }
        .tint(.primary)
        .overlay { if foundApps.isEmpty, foundDocuments.isEmpty { ContentUnavailableView.search(text: search.trimmed) } }
    }

    private func openFirst() {
        if let app = foundApps.first { open(app, from: "search") } else if let document = foundDocuments.first { open(document) }
    }

    private func open(_ document: WalletDocument) {
        router.walletDocumentID = document.id
        open(.wallet, from: "icon")
    }

    private func refresh() async {
        async let one: Void = climate.refresh()
        async let two: Void = expenses.refresh()
        async let three: Void = apps.contains(.vpn) ? vpn.refresh(brief: true) : ()
        async let four: Void = unlocks.refresh()
        async let five: Void = plugs.refresh()
        async let six: Void = savings.refresh()
        _ = await (one, two, three, four, five, six)
    }

    private func open(_ app: MiniApp, from source: String) {
        self.source = source
        router.app = app
    }

    private func widget(_ app: MiniApp, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { open(app, from: "widget") } label: {
                HStack(spacing: 8) {
                    AppIcon(app: app, size: 24)
                    Text(app.name).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Abre \(app.name)")
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { open(app, from: "widget") }
        .matchedTransitionSource(id: "widget-\(app.id)", in: namespace) { $0.clipShape(.rect(cornerRadius: 28, style: .continuous)) }
    }

    @ViewBuilder private func screen(for app: MiniApp) -> some View {
        switch app {
        case .climate: ClimateScreen(store: climate, me: person.member)
        case .plugs: PlugsScreen(store: plugs)
        case .boxes: BoxesScreen(store: boxes)
        case .expenses: ExpensesScreen(store: expenses)
        case .savings: SavingsScreen(store: savings)
        case .regina: PiggyScreen(store: piggy, child: .regina)
        case .andres: PiggyScreen(store: piggy, child: .andres)
        case .wallet: WalletScreen(store: wallet)
        case .printing: PrintScreen()
        case .scanning: ScanScreen(store: scans)
        case .translator: TranslatorScreen(api: api, cacheName: "apps-\(person.id)")
        case .vpn: VPNScreen(store: vpn)
        case .blocking: BlockingScreen()
        case .gym: if let store = GymPhone.shared.store { GymScreen(store: store) }
        }
    }
}

private struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let colors: [Color] = dark
            ? [.init(red: 0.05, green: 0.09, blue: 0.17), .init(red: 0.07, green: 0.08, blue: 0.15), .init(red: 0.13, green: 0.08, blue: 0.14),
               .init(red: 0.04, green: 0.06, blue: 0.11), .init(red: 0.06, green: 0.06, blue: 0.10), .init(red: 0.09, green: 0.06, blue: 0.10),
               .init(red: 0.02, green: 0.03, blue: 0.05), .init(red: 0.02, green: 0.02, blue: 0.04), .init(red: 0.03, green: 0.02, blue: 0.04)]
            : [.init(red: 0.80, green: 0.89, blue: 1.00), .init(red: 0.88, green: 0.88, blue: 1.00), .init(red: 1.00, green: 0.88, blue: 0.82),
               .init(red: 0.90, green: 0.94, blue: 1.00), .init(red: 0.95, green: 0.94, blue: 1.00), .init(red: 1.00, green: 0.94, blue: 0.90),
               .init(red: 0.96, green: 0.97, blue: 0.99), .init(red: 0.97, green: 0.97, blue: 0.99), .init(red: 0.99, green: 0.97, blue: 0.96)]
        MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.55, 0.5], [1, 0.4], [0, 1], [0.5, 1], [1, 1]], colors: colors)
    }
}

/// The way out of a mini app.
struct CloseAppButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Cerrar", systemImage: "chevron.down") { dismiss() }
        }
    }
}

/// Every room with its switch, which is most of what one opens Aires for.
private struct ClimateWidget: View {
    let store: ClimateStore

    var body: some View {
        if store.units.isEmpty {
            Text(store.failure ?? (store.isConfigured ? "Buscando los aires" : "Sin aires conectados")).font(.subheadline).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 12) {
                ForEach(store.units) { unit in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(unit.name).font(.body.weight(.medium))
                            Text(detail(unit)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let state = unit.state, unit.online {
                            if state.power {
                                Text(Format.temperature(state.targetTemperature)).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(ClimateLabel.color(state.mode))
                            }
                            Toggle(unit.name, isOn: Binding { unit.isOn } set: { store.setPower(unit, $0) }).labelsHidden().tint(.blue)
                        }
                    }
                    .frame(minHeight: 40)
                }
            }
            .animation(.snappy, value: store.units)
        }
    }

    private func detail(_ unit: ClimateUnit) -> String {
        guard unit.online, let state = unit.state else { return "Sin conexión" }
        return state.indoorTemperature.map { "Adentro \(Format.temperature($0))" } ?? (state.power ? "Prendido" : "Apagado")
    }
}

private struct ExpensesWidget: View {
    let store: ExpenseStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Format.month(store.month)).font(.subheadline).foregroundStyle(.secondary)
                Text(Format.money(store.summary?.total ?? 0, cents: false)).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().contentTransition(.numericText(value: store.summary?.total ?? 0)).redacted(reason: store.summary == nil ? .placeholder : [])
            }
            if let summary = store.summary, summary.total > 0 { CategoryBar(shares: summary.byCategory).frame(height: 10) }
            ForEach(store.expenses.prefix(3)) { expense in
                HStack(spacing: 8) {
                    Text(expense.emoji ?? "💸")
                    Text(expense.description).lineLimit(1)
                    Spacer()
                    Text(Format.money(expense.amount, expense.currency)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
