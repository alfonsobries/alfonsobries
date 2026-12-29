import SwiftUI

/// A child's bank. They can look at all of it and play; whatever changes the
/// money or the wishes asks for a parent first.
struct PiggyScreen: View {
    let store: PiggyStore
    let child: PiggyChild

    @Environment(\.scenePhase) private var phase
    @State private var gate = ParentGate()
    @State private var voice = PiggyVoice()
    @State private var sheet: Sheet?
    @State private var mood = PiggyChild.Mood.happy
    @State private var isEditing = false
    @State private var isShowingAll = false
    @State private var buying: PiggyWish?
    @State private var problem: String?

    enum Sheet: Identifiable {
        case money(isIn: Bool), entry(PiggyEntry), newWish, wish(PiggyWish), choice(PiggyWish)
        var id: String {
            switch self {
            case let .money(isIn): "money-\(isIn)"
            case let .entry(entry): "entry-\(entry.id)"
            case .newWish: "wish"
            case let .wish(wish): "wish-\(wish.id)"
            case let .choice(wish): "choice-\(wish.id)"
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
                case let .entry(entry): PiggyMoneySheet(store: store, child: child, entry: entry, isIn: entry.amount > 0)
                case .newWish: PiggyWishSheet(store: store, child: child, wish: nil)
                case let .wish(wish): PiggyWishSheet(store: store, child: child, wish: wish)
                case let .choice(wish): PiggyChoiceScreen(store: store, voice: voice, child: child, wish: wish)
                }
            }
            .tint(child.tint).fontDesign(.rounded)
        }
        .confirmationDialog("¿Comprar \(buying?.name ?? "")?", isPresented: Binding { buying != nil } set: { if !$0 { buying = nil } }, titleVisibility: .visible, presenting: buying) { wish in
            Button("Comprar por \(PiggyText.money(wish.price))") { Task { await buy(wish) } }
        } message: { _ in Text("El dinero sale del frasco.") }
        .problem("No se pudo", $problem)
        .problem("Falta el código", $gate.problem)
        .task { await store.refresh() }
        .onChange(of: store.bank(of: child)?.balance) { old, new in if let old, let new { react(from: old, to: new) } }
        .onChange(of: phase) { _, phase in
            if phase == .background { isEditing = false }
            if phase == .active { Task { await store.refresh() } }
        }
        .onDisappear { voice.stop() }
    }

    private func content(_ bank: PiggyBank) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if store.failure != nil { StaleBanner() }
                jar(bank)
                if let dream = bank.dream { dreamCard(dream, bank) } else { noDream }
                if let dream = bank.dream { choiceButton(dream) }
                let others = bank.pending.filter { $0.id != bank.dream?.id }
                if !others.isEmpty || (isEditing && bank.dream != nil) { wishes(others, bank) }
                if !bank.bought.isEmpty { shelf(bank.bought) }
                if !bank.entries.isEmpty { history(bank) }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await store.refresh() }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                ParentButton(title: "Meter", symbol: "plus") { ask("Meter dinero al banco de \(child.name)") { sheet = .money(isIn: true) } }
                if bank.balance > 0 { ParentButton(title: "Sacar", symbol: "minus", isProminent: false) { ask("Sacar dinero del banco de \(child.name)") { sheet = .money(isIn: false) } } }
            }
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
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

            PiggyJar(balance: bank.balance, child: child) { voice.playClink() }
                .frame(height: 340)
                .padding(.leading, 96)
                .overlay(alignment: .bottomLeading) { face(bank) }
        }
        .frame(maxWidth: .infinity)
        .background { LinearGradient(colors: child.sky, startPoint: .top, endPoint: .bottom) }
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .animation(.smooth, value: bank.balance)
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

    private func face(_ bank: PiggyBank) -> some View {
        Button { voice.say(PiggyText.summary(bank)) } label: {
            child.face(voice.isSpeaking ? .excited : mood).resizable().scaledToFit().frame(width: 164, height: 200, alignment: .bottom)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "speaker.wave.2.fill").font(.subheadline.weight(.bold)).foregroundStyle(child.tint)
                        .symbolEffect(.variableColor.iterative, isActive: voice.isSpeaking)
                        .frame(width: 38, height: 38).background(.white, in: .circle).offset(x: 6, y: 4)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .padding(.leading, 6)
        .accessibilityLabel("Escuchar cuánto tiene \(child.name)")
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
            HStack(spacing: 12) {
                PiggySpeaker(voice: voice, text: missing > 0 ? "\(wish.name) cuesta \(PiggyText.pesos(wish.price)). Te faltan \(PiggyText.pesos(missing))." : "¡Ya te alcanza para \(wish.name)!")
                if missing == 0 { ParentButton(title: "Comprar", symbol: "gift.fill") { ask("Comprar \(wish.name)") { buying = wish } } }
            }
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
        Button { sheet = .choice(dream) } label: {
            HStack(spacing: 14) {
                HStack(spacing: -8) {
                    Text("🍬").font(.system(size: 38)).rotationEffect(.degrees(-10))
                    PiggyPicture(store: store, wish: dream, side: 50)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("¿Qué prefiero?").font(.title3.weight(.bold))
                    Text("Comprar algo hoy o seguir ahorrando").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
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
                    Button { voice.say(missing > 0 ? "\(wish.name). Te faltan \(PiggyText.pesos(missing))." : "\(wish.name). ¡Ya te alcanza!") } label: {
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
                    .buttonStyle(.pressable).accessibilityHint("Lo dice en voz alta")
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
                        Button { if isEditing { sheet = .wish(wish) } else { voice.say("\(wish.name). Lo compraste con tu ahorro.") } } label: {
                            VStack(spacing: 4) {
                                PiggyPicture(store: store, wish: wish, side: 76)
                                Text(wish.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(PiggyText.money(wish.price)).font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(width: 92)
                        }
                        .buttonStyle(.pressable)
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
                    Button { if isEditing { sheet = .entry(entry) } else { voice.say(Self.told(entry)) } } label: {
                        HStack(spacing: 12) {
                            Text(entry.emoji).font(.system(size: 27)).frame(width: 48, height: 48)
                                .background((entry.amount > 0 ? Color.green : .orange).opacity(0.16), in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.note ?? (entry.amount > 0 ? "Entró dinero" : "Salió dinero")).font(.body.weight(.medium)).lineLimit(1)
                                Text(Format.day(entry.happenedOn.date)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text((entry.amount > 0 ? "+" : "−") + PiggyText.money(abs(entry.amount))).font(.headline).monospacedDigit().foregroundStyle(entry.amount > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.orange)).brightness(-0.08)
                            if isEditing { Image(systemName: "pencil").foregroundStyle(.tint) }
                        }
                        .frame(minHeight: 56).contentShape(.rect)
                    }
                    .buttonStyle(.pressable).accessibilityHint(isEditing ? "Lo edita" : "Lo dice en voz alta")
                }
            }
            if bank.entries.count > 6 {
                Button(isShowingAll ? "Ver menos" : "Ver todo") { withAnimation { isShowingAll.toggle() } }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .card(padding: 18, radius: 28)
    }

    private static func told(_ entry: PiggyEntry) -> String {
        let amount = PiggyText.pesos(abs(entry.amount))
        return "\(entry.note ?? "") \(entry.amount > 0 ? "Entraron" : "Salieron") \(amount)."
    }

    private func title(_ text: String) -> some View { Text(text).font(.headline).accessibilityAddTraits(.isHeader) }

    // MARK: Actions

    private func ask(_ reason: String, then action: @escaping () -> Void) {
        Task { if await gate.pass(reason) { action() } }
    }

    private func buy(_ wish: PiggyWish) async {
        do { try await store.buy(wish, key: UUID()) } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func react(from old: Int, to new: Int) {
        guard new != old else { return }
        if new > old { voice.playClink() }
        withAnimation(.bouncy) { mood = new > old ? .excited : .proud }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation { mood = .happy }
        }
    }
}
