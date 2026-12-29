import SwiftUI

/// A child's bank. They can look at all of it and play; whatever changes the
/// money or the wishes asks for a parent first.
struct PiggyScreen: View {
    let store: PiggyStore
    let child: PiggyChild

    @Environment(\.scenePhase) private var phase
    @State private var gate = ParentGate()
    @State private var sheet: Sheet?
    @State private var isEditing = false
    @State private var isShowingAll = false
    @State private var buying: PiggyWish?
    @State private var problem: String?

    enum Sheet: Identifiable {
        case money(isIn: Bool), count, entry(PiggyEntry), newWish, wish(PiggyWish), choice(PiggyWish), compare(PiggyWish, PiggyWish)
        var id: String {
            switch self {
            case let .money(isIn): "money-\(isIn)"
            case .count: "count"
            case let .entry(entry): "entry-\(entry.id)"
            case .newWish: "wish"
            case let .wish(wish): "wish-\(wish.id)"
            case let .choice(wish): "choice-\(wish.id)"
            case let .compare(first, second): "compare-\(first.id)-\(second.id)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let bank = store.bank(of: child) {
                    content(bank)
                } else if let failure = store.failure {
                    FailureView(message: failure) { await store.refresh() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(child.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                CloseAppButton()
                if store.bank(of: child) != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        if isEditing {
                            Button("Listo", systemImage: "checkmark") { withAnimation { isEditing = false } }
                        } else {
                            Button("Editar, para papás", systemImage: "lock.fill") { ask("Editar el banco de \(child.name)") { withAnimation { isEditing = true } } }
                        }
                    }
                }
            }
        }
        .tint(child.tint)
        .fontDesign(.rounded)
        .sheet(item: $sheet) { item in
            Group {
                switch item {
                case let .money(isIn): PiggyMoneySheet(store: store, child: child, entry: nil, isIn: isIn)
                case .count: PiggyCountSheet(store: store, child: child)
                case let .entry(entry): PiggyMoneySheet(store: store, child: child, entry: entry, isIn: entry.amount > 0)
                case .newWish: PiggyWishSheet(store: store, child: child, wish: nil)
                case let .wish(wish): PiggyWishSheet(store: store, child: child, wish: wish)
                case let .choice(wish): PiggyChoiceScreen(store: store, child: child, wish: wish)
                case let .compare(first, second): PiggyCompareScreen(store: store, child: child, first: first, second: second)
                }
            }
            .tint(child.tint).fontDesign(.rounded)
        }
        .confirmationDialog("¿Comprar \(buying?.name ?? "")?", isPresented: Binding { buying != nil } set: { if !$0 { buying = nil } }, titleVisibility: .visible, presenting: buying) { wish in
            PiggyPayButtons(bank: store.bank(of: child), price: wish.price) { place in Task { await buy(wish, from: place) } }
        } message: { wish in Text(store.bank(of: child)?.payment(wish.price) ?? "") }
        .problem("No se pudo", $problem)
        .problem("Falta el código", $gate.problem)
        .task { await store.refresh() }
        .onChange(of: phase) { _, phase in
            if phase == .background { isEditing = false }
            if phase == .active { Task { await store.refresh() } }
        }
    }

    private func content(_ bank: PiggyBank) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if store.failure != nil { StaleBanner() }
                jar(bank)
                if let dream = bank.dream { dreamCard(dream, bank) } else { noDream }
                let others = bank.pending.filter { $0.id != bank.dream?.id }
                if let dream = bank.dream {
                    if let other = others.first { compareButton(dream, other) }
                    choiceButton(dream)
                }
                if !others.isEmpty || (isEditing && bank.dream != nil) { wishes(others, bank) }
                if !bank.bought.isEmpty { shelf(bank.bought) }
                if !bank.entries.isEmpty { history(bank) }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
    }

    // MARK: The jar

    private func jar(_ bank: PiggyBank) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: -4) {
                Text(PiggyText.money(bank.balance)).font(.system(size: 62, weight: .heavy, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                    .contentTransition(.numericText(value: Double(bank.balance)))
                coinCount(bank.balance).font(.headline)
            }
            .foregroundStyle(.black.opacity(0.82))
            .padding(.top, 20)
            .accessibilityElement(children: .combine)

            if bank.usesPiggy { places(bank).padding(.horizontal, 16).padding(.top, 12) }
            PiggyJar(balance: bank.balance, child: child).frame(height: 340)
            HStack(spacing: 10) {
                ParentButton(title: "Meter", symbol: "plus") { ask("Meter dinero al banco de \(child.name)") { sheet = .money(isIn: true) } }
                if bank.balance > 0 { ParentButton(title: "Sacar", symbol: "minus", isProminent: false) { ask("Sacar dinero del banco de \(child.name)") { sheet = .money(isIn: false) } } }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .background { LinearGradient(colors: child.sky, startPoint: .top, endPoint: .bottom) }
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .animation(.smooth, value: bank.balance)
    }

    /// Where the coins of the jar really are.
    private func places(_ bank: PiggyBank) -> some View {
        HStack(spacing: 10) {
            place(.parents, bank)
            Button { ask("Contar la alcancía de \(child.name)") { sheet = .count } } label: { place(.piggy, bank) }
                .buttonStyle(.pressable).accessibilityHint("Para papás: cuenta lo que hay")
        }
    }

    private func place(_ place: PiggyPlace, _ bank: PiggyBank) -> some View {
        HStack(spacing: 8) {
            Text(place.emoji).font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(PiggyText.money(bank.held(place))).font(.headline).monospacedDigit().contentTransition(.numericText(value: Double(bank.held(place))))
                Text(place.name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            if place == .piggy { Image(systemName: "lock.fill").font(.caption2).opacity(0.5).accessibilityHidden(true) }
        }
        .foregroundStyle(.black.opacity(0.82))
        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 54)
        .background(.white.opacity(0.55), in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect).accessibilityElement(children: .combine)
    }

    private func coinCount(_ balance: Int) -> some View {
        let coins = PiggyCoin.count(balance)
        return HStack(spacing: 12) {
            ForEach(PiggyCoin.allCases.filter { coins[$0, default: 0] > 0 }, id: \.self) { coin in
                HStack(spacing: 4) {
                    coin.image.resizable().scaledToFit().frame(width: 24, height: 24).accessibilityLabel("monedas de \(coin.rawValue)")
                    Text("\(coins[coin, default: 0])").monospacedDigit()
                }
            }
        }
        .frame(minHeight: 26)
    }

    // MARK: Wishes

    private func dreamCard(_ wish: PiggyWish, _ bank: PiggyBank) -> some View {
        let missing = bank.missing(for: wish)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                title("Estoy ahorrando para")
                Spacer()
                if isEditing { pencil(wish) }
            }
            HStack(spacing: 16) {
                PiggyPicture(store: store, wish: wish, progress: bank.progress(wish), side: 128)
                VStack(alignment: .leading, spacing: 4) {
                    Text(wish.name).font(.title2.weight(.bold)).lineLimit(2)
                    Text("Cuesta \(PiggyText.money(wish.price))").foregroundStyle(.secondary)
                    Text(missing > 0 ? "Faltan \(PiggyText.money(missing))" : "¡Ya te alcanza!").font(.title3.weight(.bold)).foregroundStyle(.tint).contentTransition(.numericText(value: Double(missing))).padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            PiggyPlaces(price: wish.price, amount: bank.balance)
            if missing == 0 { ParentButton(title: "Comprar", symbol: "gift.fill") { ask("Comprar \(wish.name)") { buying = wish } } }
        }
        .card(padding: 18, radius: 28)
        .animation(.smooth, value: bank)
    }

    private var noDream: some View {
        VStack(spacing: 12) {
            child.face(.curious).resizable().scaledToFit().frame(height: 110).padding([.horizontal, .top], 14).background(LinearGradient(colors: child.sky, startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 28, style: .continuous)).accessibilityHidden(true)
            Text("¿Qué te gustaría comprar?").font(.title3.weight(.bold))
            Text("Elijan algo juntos y aquí se verá cuánto falta.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            ParentButton(title: "Agregar", symbol: "plus") { ask("Agregar algo que quiere \(child.name)") { sheet = .newWish } }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 20, radius: 28)
    }

    private func choiceButton(_ dream: PiggyWish) -> some View {
        question("¿Qué prefiero?", "Comprar algo hoy o seguir ahorrando") { sheet = .choice(dream) } pictures: {
            Text("🍬").font(.system(size: 38)).rotationEffect(.degrees(-10))
            PiggyPicture(store: store, wish: dream, side: 50)
        }
    }

    private func compareButton(_ dream: PiggyWish, _ other: PiggyWish) -> some View {
        question("¿Cuál compro?", "Ver qué pasa si compro uno o el otro") { sheet = .compare(dream, other) } pictures: {
            PiggyPicture(store: store, wish: dream, side: 46)
            PiggyPicture(store: store, wish: other, side: 46)
        }
    }

    private func question(_ title: String, _ detail: String, open: @escaping () -> Void, @ViewBuilder pictures: () -> some View) -> some View {
        Button(action: open) {
            HStack(spacing: 14) {
                HStack(spacing: -8) { pictures() }.frame(minWidth: 88)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.bold))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.headline).foregroundStyle(.tertiary)
            }
            .card(padding: 18, radius: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private func wishes(_ wishes: [PiggyWish], _ bank: PiggyBank) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                title("También quiero")
                Spacer()
                if isEditing { Button("Agregar", systemImage: "plus") { sheet = .newWish }.font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
            }
            ForEach(wishes) { wish in
                let missing = bank.missing(for: wish)
                HStack(spacing: 14) {
                    Button { sheet = bank.dream.map { .compare($0, wish) } } label: {
                        HStack(spacing: 14) {
                            PiggyPicture(store: store, wish: wish, progress: bank.progress(wish), side: 62)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(wish.name).font(.headline).lineLimit(1)
                                    Spacer(minLength: 6)
                                    Text(PiggyText.money(wish.price)).font(.subheadline).foregroundStyle(.secondary)
                                }
                                ProgressView(value: bank.progress(wish))
                                Text(missing > 0 ? "Faltan \(PiggyText.money(missing))" : "¡Ya te alcanza!").font(.subheadline.weight(missing > 0 ? .regular : .bold)).foregroundStyle(missing > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable).accessibilityHint("Lo compara con lo que más quiere")
                    if isEditing {
                        pencil(wish)
                    } else if missing == 0 {
                        Button("Comprar \(wish.name)", systemImage: "gift.fill") { ask("Comprar \(wish.name)") { buying = wish } }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44).background(.tint.opacity(0.14), in: .circle).buttonStyle(.pressable).foregroundStyle(.tint)
                    }
                }
            }
        }
        .card(padding: 18, radius: 28)
    }

    private func shelf(_ wishes: [PiggyWish]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title("Lo compré con mi ahorro")
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(wishes) { wish in
                        Button { sheet = .wish(wish) } label: {
                            VStack(spacing: 4) {
                                PiggyPicture(store: store, wish: wish, side: 76)
                                Text(wish.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(PiggyText.money(wish.price)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(width: 92)
                        }
                        .buttonStyle(.pressable).allowsHitTesting(isEditing).accessibilityRemoveTraits(isEditing ? [] : .isButton)
                    }
                }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
        .card(padding: 18, radius: 28)
    }

    private func pencil(_ wish: PiggyWish) -> some View {
        Button("Editar \(wish.name)", systemImage: "pencil") { sheet = .wish(wish) }
            .labelStyle(.iconOnly).font(.headline).frame(width: 44, height: 44).background(Color(.tertiarySystemFill), in: .circle).buttonStyle(.pressable)
    }

    // MARK: Where the money came from

    private func history(_ bank: PiggyBank) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title("La historia de mi dinero")
            LazyVStack(spacing: 6) {
                ForEach(isShowingAll ? bank.entries : Array(bank.entries.prefix(6))) { entry in
                    Button { sheet = .entry(entry) } label: {
                        HStack(spacing: 12) {
                            Text(entry.emoji).font(.system(size: 27)).frame(width: 48, height: 48)
                                .background((entry.amount > 0 ? Color.green : .orange).opacity(0.16), in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.note ?? (entry.amount > 0 ? "Entró dinero" : "Salió dinero")).font(.body.weight(.medium)).lineLimit(1)
                                Text(Format.day(entry.happenedOn.date) + (entry.place == .piggy ? " · Mi alcancía" : "")).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text((entry.amount > 0 ? "+" : "−") + PiggyText.money(abs(entry.amount))).font(.headline).monospacedDigit().foregroundStyle(entry.amount > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.orange)).brightness(-0.08)
                            if isEditing { Image(systemName: "pencil").foregroundStyle(.tint) }
                        }
                        .frame(minHeight: 56).contentShape(.rect)
                    }
                    .buttonStyle(.pressable).allowsHitTesting(isEditing).accessibilityRemoveTraits(isEditing ? [] : .isButton).accessibilityHint(isEditing ? "Lo edita" : "")
                }
            }
            if bank.entries.count > 6 {
                Button(isShowingAll ? "Ver menos" : "Ver todo") { withAnimation { isShowingAll.toggle() } }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .card(padding: 18, radius: 28)
    }

    private func title(_ text: String) -> some View { Text(text).font(.headline).accessibilityAddTraits(.isHeader) }

    // MARK: Actions

    private func ask(_ reason: String, then action: @escaping () -> Void) {
        Task { if await gate.pass(reason) { action() } }
    }

    private func buy(_ wish: PiggyWish, from place: PiggyPlace?) async {
        do { try await store.buy(wish, from: place, key: UUID()) } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}
