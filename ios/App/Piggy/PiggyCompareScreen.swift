import SwiftUI

/// Two things they want, side by side: what buying one leaves for the other.
/// Moving the coins here changes nothing: only a parent can make it real.
struct PiggyCompareScreen: View {
    let store: PiggyStore
    let child: PiggyChild

    @Environment(\.dismiss) private var dismiss
    @State private var gate = ParentGate()
    @State private var pair: [PiggyWish]
    /// The one they are trying to buy, by its place in the pair.
    @State private var chosen: Int?
    @State private var isBuying = false
    @State private var isAskingWhere = false
    @State private var problem: String?

    init(store: PiggyStore, child: PiggyChild, first: PiggyWish, second: PiggyWish) {
        (self.store, self.child) = (store, child)
        _pair = State(initialValue: [first, second])
    }

    private var bank: PiggyBank? { store.bank(of: child) }
    private var balance: Int { bank?.balance ?? 0 }
    private var spare: [PiggyWish] { (bank?.pending ?? []).filter { wish in !pair.contains { $0.id == wish.id } } }
    private func versus(buying index: Int) -> PiggyVersus { PiggyVersus(balance: balance, price: pair[index].price, other: pair[1 - index].price) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 14) {
                        savings
                        HStack(alignment: .top, spacing: 12) {
                            column(0)
                            column(1)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if let chosen { story(chosen).id("story").transition(.scale(scale: 0.94).combined(with: .opacity)) } else {
                            Text("Toca uno para ver qué pasa si lo compras").font(.headline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
                // What happens is the point, so it never stays below the fold.
                .task(id: chosen) {
                    guard chosen != nil else { return }
                    try? await Task.sleep(for: .seconds(0.7))
                    if !Task.isCancelled { withAnimation(.smooth) { scroll.scrollTo("story", anchor: .bottom) } }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("¿Cuál compro?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if let chosen, versus(buying: chosen).canBuy { buyButton(pair[chosen]).padding(.horizontal, 20).padding(.bottom, 8) }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: chosen)
        .problem("No se pudo", $problem)
        .problem("Falta el código", $gate.problem)
    }

    // MARK: What they have

    private var savings: some View {
        let left = chosen.map { versus(buying: $0).left } ?? balance
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(chosen == nil ? "Tengo" : "Me quedarían").font(.headline)
                Spacer()
                Text(PiggyText.money(left)).font(.title.weight(.heavy)).monospacedDigit().foregroundStyle(.tint).contentTransition(.numericText(value: Double(left)))
            }
            if balance > 0 { PiggyPlaces(price: balance, amount: left, size: 20) }
        }
        .card(padding: 16, radius: 28)
    }

    // MARK: The two of them

    private func column(_ index: Int) -> some View {
        let wish = pair[index]
        return PiggyOptionCard(name: wish.name, price: wish.price, isChosen: chosen == index) {
            withAnimation(.smooth) { chosen = index }
        } picture: {
            PiggyPicture(store: store, wish: wish, progress: PiggyMath.progress(coins(for: index), of: wish.price), side: 84)
        } coins: {
            PiggyPlaces(price: wish.price, amount: coins(for: index), size: 18)
        }
        .overlay(alignment: .topTrailing) {
            if !spare.isEmpty {
                Button("Cambiar \(wish.name) por otro", systemImage: "arrow.triangle.2.circlepath") { swap(index) }
                    .labelStyle(.iconOnly).font(.subheadline.weight(.bold)).foregroundStyle(.tint)
                    .frame(width: 44, height: 44).contentShape(.rect).buttonStyle(.pressable)
            }
        }
    }

    /// The coins each one gets: all it needs when chosen, what is left when not.
    private func coins(for index: Int) -> Int {
        guard let chosen, chosen != index else { return balance }
        return versus(buying: chosen).left
    }

    /// Goes through the others in order, and starts over.
    private func swap(_ index: Int) {
        let all = bank?.pending ?? []
        let start = all.firstIndex { $0.id == pair[index].id } ?? 0
        let next = (1 ... max(1, all.count)).lazy.map { all[(start + $0) % all.count] }.first { wish in !pair.contains { $0.id == wish.id } }
        guard let next else { return }
        withAnimation(.smooth) { (pair[index], chosen) = (next, nil) }
    }

    // MARK: What happens

    private func story(_ index: Int) -> some View {
        let versus = versus(buying: index)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                child.face(versus.missingOther == 0 ? .proud : .curious).resizable().scaledToFit().frame(width: 34, height: 42, alignment: .bottom).padding([.horizontal, .top], 5)
                    .background(LinearGradient(colors: child.sky, startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 14, style: .continuous)).clipShape(.rect(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
                Text(versus.canBuy ? "Si lo compras hoy" : "Si juntas para comprarlo").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            }
            step(versus.spending) { PiggyPicture(store: store, wish: pair[index], side: 40) }
            step(versus.remaining) { PiggyCoin.ten.image.resizable().scaledToFit().frame(width: 32, height: 32) }
            step(versus.effect) { PiggyPicture(store: store, wish: pair[1 - index], progress: PiggyMath.progress(versus.left, of: pair[1 - index].price), side: 40) }
        }
        .card(padding: 16, radius: 28)
    }

    private func step(_ text: String, @ViewBuilder picture: () -> some View) -> some View {
        HStack(spacing: 14) {
            picture().frame(width: 44, height: 44).accessibilityHidden(true)
            Text(text).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Buying

    private func buyButton(_ wish: PiggyWish) -> some View {
        ParentButton(title: "Comprar \(wish.name)", symbol: "gift.fill") {
            Task { if await gate.pass("Comprar \(wish.name)") { isAskingWhere = true } }
        }
        .disabled(isBuying)
        .confirmationDialog("¿Comprar \(wish.name)?", isPresented: $isAskingWhere, titleVisibility: .visible) {
            PiggyPayButtons(bank: bank, price: wish.price) { place in Task { await buy(wish, from: place) } }
        } message: { Text(bank?.payment(wish.price) ?? "") }
    }

    private func buy(_ wish: PiggyWish, from place: PiggyPlace?) async {
        isBuying = true
        defer { isBuying = false }
        do { try await store.buy(wish, from: place, key: UUID()); dismiss() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}
