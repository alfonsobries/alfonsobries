import SwiftUI

/// Something small today against what they are saving for. Moving the coins
/// here changes nothing: only a parent can make it real.
struct PiggyChoiceScreen: View {
    let store: PiggyStore
    let child: PiggyChild
    let wish: PiggyWish

    private enum Side { case treat, dream }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gate = ParentGate()
    @State private var treat = PiggyTreat.usual[0]
    @State private var side: Side?
    @State private var bites = 0
    @State private var isMakingTreat = false
    @State private var custom: PiggyTreat?
    @State private var key = UUID()
    @State private var isBuying = false
    @State private var isAskingWhere = false
    @State private var problem: String?

    private var bank: PiggyBank? { store.bank(of: child) }
    private var balance: Int { bank?.balance ?? 0 }
    private var choice: PiggyChoice { PiggyChoice(balance: balance, dream: wish.price, treat: treat.price) }
    private var isSpending: Bool { side == .treat && choice.canBuy }
    private var treats: [PiggyTreat] { (custom.map { [$0] } ?? []) + PiggyTreat.usual }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    picker
                    HStack(alignment: .top, spacing: 12) {
                        treatCard
                        dreamCard
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if side != nil { outcome.transition(.scale(scale: 0.94).combined(with: .opacity)) } else {
                        Text("Toca uno para ver qué pasa").font(.headline).foregroundStyle(.secondary).padding(.top, 6)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("¿Qué prefiero?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { decision.padding(.horizontal, 20).padding(.bottom, 8) }
        }
        .sheet(isPresented: $isMakingTreat) {
            PiggyTreatSheet(treat: custom) { made in
                custom = made
                choose(made)
            }
            .tint(child.tint).fontDesign(.rounded)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: side)
        .problem("No se pudo", $problem)
        .problem("Falta el código", $gate.problem)
        .task(id: "\(treat.id)-\(isSpending)") { await eat() }
    }

    private var picker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(treats) { item in
                    let isChosen = item == treat
                    Button { choose(item) } label: {
                        VStack(spacing: 2) {
                            Text(item.emoji).font(.system(size: 36))
                            Text(PiggyText.money(item.price)).font(.subheadline.weight(.bold)).monospacedDigit()
                        }
                        .frame(width: 74, height: 82)
                        .background(isChosen ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)), in: .rect(cornerRadius: 22, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.tint, lineWidth: isChosen ? 2.5 : 0) }
                    }
                    .buttonStyle(.pressable).accessibilityLabel("\(item.name), \(PiggyText.pesos(item.price))").accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                Button { isMakingTreat = true } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title2.weight(.bold)).frame(height: 36)
                        Text("Otro").font(.subheadline.weight(.bold))
                    }
                    .frame(width: 74, height: 82).background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.pressable)
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
    }

    private var treatCard: some View {
        card(.treat, name: treat.name, price: treat.price) {
            ZStack {
                Text(treat.emoji).font(.system(size: 78)).scaleEffect(1 - Double(bites) * 0.24, anchor: .bottom).opacity(bites >= 4 ? 0 : 1)
                if bites >= 4 { Text("🍽️").font(.system(size: 58)).transition(.opacity) }
            }
            .frame(height: 104).accessibilityHidden(true)
        } coins: {
            PiggyPlaces(price: treat.price, amount: isSpending ? treat.price : 0, size: 24)
        }
    }

    private var dreamCard: some View {
        let left = isSpending ? balance - treat.price : balance
        return card(.dream, name: wish.name, price: wish.price) {
            PiggyPicture(store: store, wish: wish, progress: PiggyMath.progress(left, of: wish.price), side: 104)
        } coins: {
            PiggyPlaces(price: wish.price, amount: left, size: 24)
        }
    }

    private func card(_ which: Side, name: String, price: Int, @ViewBuilder picture: () -> some View, @ViewBuilder coins: () -> some View) -> some View {
        Button {
            withAnimation(.smooth) { side = which }
        } label: {
            VStack(spacing: 8) {
                picture()
                Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text(PiggyText.money(price)).font(.title3.weight(.heavy)).foregroundStyle(.tint)
                coins()
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.tint, lineWidth: side == which ? 4 : 0) }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(side == which ? .isSelected : [])
    }

    private var outcome: some View {
        let text = said(side ?? .dream)
        return HStack(alignment: .top, spacing: 12) {
            child.face(side == .dream ? .proud : .curious).resizable().scaledToFit().frame(width: 68, height: 92, alignment: .bottom).padding([.horizontal, .top], 6).background(LinearGradient(colors: child.sky, startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 20, style: .continuous)).clipShape(.rect(cornerRadius: 20, style: .continuous)).accessibilityHidden(true)
            Text(text).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .card(padding: 16, radius: 28)
    }

    @ViewBuilder private var decision: some View {
        switch side {
        case .treat where choice.canBuy:
            ParentButton(title: "Comprar \(treat.name)", symbol: "bag.fill") { Task { await askToBuy() } }.disabled(isBuying)
                .confirmationDialog("¿Comprar \(treat.name)?", isPresented: $isAskingWhere, titleVisibility: .visible) {
                    PiggyPayButtons(bank: bank, price: treat.price) { place in Task { await buy(from: place) } }
                } message: { Text(bank?.payment(treat.price) ?? "") }
        case .dream:
            Button { dismiss() } label: { Label("Lo guardo", systemImage: "heart.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.glassProminent)
        default: EmptyView()
        }
    }

    private func said(_ side: Side) -> String { side == .treat ? choice.text(treatLasts: treat.lasts) : choice.savingText }
    private func choose(_ item: PiggyTreat) {
        withAnimation(.smooth) { (treat, side) = (item, nil) }
        key = UUID()
    }

    /// Bite by bite, what doesn't last is gone.
    private func eat() async {
        bites = 0
        guard isSpending, !treat.lasts else { return }
        if reduceMotion { return bites = 4 }
        for bite in 1 ... 4 {
            try? await Task.sleep(for: .seconds(bite == 1 ? 1.4 : 0.7))
            guard !Task.isCancelled else { return }
            withAnimation(.bouncy(duration: 0.3)) { bites = bite }
        }
    }

    private func askToBuy() async {
        guard await gate.pass("Comprar \(treat.name) con el dinero de \(child.name)") else { return }
        if bank?.usesPiggy == true { isAskingWhere = true } else { await buy(from: .parents) }
    }

    private func buy(from place: PiggyPlace?) async {
        isBuying = true
        defer { isBuying = false }
        do {
            try await store.add(-treat.price, emoji: treat.emoji, note: treat.name, place: place, key: key, to: child)
            dismiss()
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// Anything they are asking for right now, with what it costs.
private struct PiggyTreatSheet: View {
    let done: (PiggyTreat) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var emoji: String
    @State private var name: String
    @State private var price: Int
    @State private var lasts: Bool

    init(treat: PiggyTreat?, done: @escaping (PiggyTreat) -> Void) {
        self.done = done
        _emoji = State(initialValue: treat?.emoji ?? "🍩")
        _name = State(initialValue: treat?.name ?? "")
        _price = State(initialValue: treat?.price ?? 0)
        _lasts = State(initialValue: treat?.lasts ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { EmojiField(emoji: $emoji).frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                Section { PiggyAmount(amount: $price) }
                Section {
                    TextField("¿Qué es?", text: $name)
                    Picker("¿Cuánto dura?", selection: $lasts) {
                        Text("Se acaba hoy").tag(false)
                        Text("Dura mucho").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("¿Qué quiere comprar?").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo", systemImage: "checkmark") {
                        done(PiggyTreat(name: name.orNil.map { String($0.prefix(40)) } ?? "Esto", emoji: emoji, price: price, lasts: lasts))
                        dismiss()
                    }
                    .disabled(price <= 0)
                }
            }
        }
        .presentationDetents([.large])
    }
}
