import SwiftUI

/// The phone's home screen, in miniature: what matters now as widgets, and an
/// icon for each app. An app grows out of whatever was touched.
struct AppsScreen: View {
    let api: API
    let person: Person

    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var climate: ClimateStore
    @State private var boxes: BoxStore
    @State private var expenses: ExpenseStore
    @State private var source = "icon"
    @Namespace private var namespace

    init(api: API, realtime: Realtime, person: Person) {
        self.api = api
        self.person = person
        let cache = DiskCache(name: "apps-\(person.id)")
        _climate = State(initialValue: ClimateStore(api: api, cache: cache))
        _boxes = State(initialValue: BoxStore(api: api, cache: cache))
        _expenses = State(initialValue: ExpenseStore(api: api, realtime: realtime, cache: cache, me: person.member ?? .alfonso))
    }

    var body: some View {
        @Bindable var router = router

        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 14) {
                        let pair = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 14))
                        pair {
                            widget(.climate) { ClimateWidget(store: climate) }
                            widget(.boxes) { BoxesWidget(store: boxes) }
                        }
                        widget(.expenses) { ExpensesWidget(store: expenses) }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 24) {
                        ForEach(MiniApp.allCases) { app in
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
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background { Wallpaper().ignoresSafeArea() }
            .navigationTitle("Apps")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.isShowingSettings = true } label: { Text(person.firstName.prefix(1)).font(.headline) }.accessibilityLabel("Ajustes")
                }
            }
            .refreshable { await refresh() }
        }
        .fullScreenCover(item: $router.app) { app in
            screen(for: app)
                .tint(app.tint)
                .navigationTransition(.zoom(sourceID: "\(source)-\(app.id)", in: namespace))
        }
        .onChange(of: router.app) { _, app in if app == nil { source = "icon" } }
        .task { await refresh() }
        .onChange(of: phase) { _, phase in if phase == .active { Task { await refresh() } } }
    }

    private func refresh() async {
        async let one: Void = climate.refresh()
        async let two: Void = boxes.refresh()
        async let three: Void = expenses.refresh()
        _ = await (one, two, three)
    }

    private func open(_ app: MiniApp, from source: String) {
        self.source = source
        router.app = app
    }

    private func widget(_ app: MiniApp, @ViewBuilder content: () -> some View) -> some View {
        Button { open(app, from: "widget") } label: {
            content()
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous))
                .matchedTransitionSource(id: "widget-\(app.id)", in: namespace) { $0.clipShape(.rect(cornerRadius: 26, style: .continuous)) }
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Abre \(app.name)")
    }

    @ViewBuilder private func screen(for app: MiniApp) -> some View {
        switch app {
        case .climate: ClimateScreen(store: climate, me: person.member)
        case .boxes: BoxesScreen(store: boxes)
        case .expenses: ExpensesScreen(store: expenses)
        case .translator: TranslatorScreen(api: api, cacheName: "apps-\(person.id)")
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

private struct WidgetHeader: View {
    let app: MiniApp

    var body: some View {
        HStack(spacing: 7) {
            AppIcon(app: app, size: 22)
            Text(app.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
    }
}

private struct ClimateWidget: View {
    let store: ClimateStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(app: .climate)
            Spacer(minLength: 12)
            if store.units.isEmpty {
                Text(store.isLoading ? " " : "Sin datos").font(.title2.weight(.semibold)).foregroundStyle(.secondary)
            } else {
                Text(store.onCount == 0 ? "Apagados" : store.onCount == 1 ? "1 prendido" : "\(store.onCount) prendidos").font(.title3.weight(.semibold)).foregroundStyle(store.onCount > 0 ? .blue : .primary).lineLimit(1).minimumScaleFactor(0.8)
                Text(store.onCount == 0 ? (store.outdoor.map { "Afuera \(Format.temperature($0))" } ?? "Todos los cuartos") : store.units.filter(\.isOn).map(\.name).joined(separator: ", "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct BoxesWidget: View {
    let store: BoxStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(app: .boxes)
            Spacer(minLength: 12)
            HStack(spacing: -8) {
                ForEach(store.boxes.prefix(4)) { box in
                    Text(box.emoji).font(.callout).frame(width: 34, height: 34).background(Color(.tertiarySystemGroupedBackground), in: .circle)
                        .overlay { Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2) }
                }
            }
            .frame(height: 34)
            Text(store.boxes.isEmpty ? (store.isLoading ? " " : "Guarda la primera") : "\(store.itemCount) cosas guardadas").font(.footnote).foregroundStyle(.secondary).padding(.top, 8).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ExpensesWidget: View {
    let store: ExpenseStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                WidgetHeader(app: .expenses)
                Spacer()
                Text(Format.month(store.month).components(separatedBy: " ").first ?? "").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(store.summary.map { Format.money($0.total, cents: false) } ?? "$0").font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit().redacted(reason: store.summary == nil ? .placeholder : [])
            if let summary = store.summary { CategoryBar(shares: summary.byCategory).frame(height: 10) }
            if let last = store.expenses.first {
                Text("\(last.emoji ?? "💸") \(last.description) · \(Format.money(last.amount, last.currency))").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
