import SwiftUI

/// A price as places for coins: the ones they have are in, the rest wait empty.
struct PiggyPlaces: View {
    let price: Int
    let amount: Int
    var size: CGFloat = 30

    var body: some View {
        if let unit = PiggyCoin.unit(for: price) {
            let places = PiggyMath.places(price: price, amount: amount, unit: unit)
            FlowRow(spacing: 5) {
                ForEach(Array(places.enumerated()), id: \.offset) { index, fill in
                    ZStack {
                        Circle().fill(.primary.opacity(0.05))
                        Circle().strokeBorder(.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        unit.image.resizable().scaledToFit()
                            .mask(alignment: .bottom) { Rectangle().frame(height: size * fill) }
                            .scaleEffect(fill > 0 ? 1 : 0.4).opacity(fill > 0 ? 1 : 0)
                    }
                    .frame(width: size, height: size)
                    .animation(.bouncy(duration: 0.4).delay(Double(index) * 0.018), value: fill)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(PiggyText.pesos(min(amount, price))) de \(PiggyText.pesos(price))")
        } else {
            ProgressView(value: PiggyMath.progress(amount, of: price)).scaleEffect(y: 3).padding(.vertical, 8)
                .accessibilityLabel("\(PiggyText.pesos(min(amount, price))) de \(PiggyText.pesos(price))")
        }
    }
}

/// One of two things to choose from, with the coins it takes.
struct PiggyOptionCard<Picture: View, Coins: View>: View {
    let name: String
    let price: Int
    let isChosen: Bool
    let choose: () -> Void
    @ViewBuilder let picture: Picture
    @ViewBuilder let coins: Coins

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                picture
                Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text(PiggyText.money(price)).font(.title3.weight(.heavy)).foregroundStyle(.tint)
                coins
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.tint, lineWidth: isChosen ? 4 : 0) }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The ways to pay, as the buttons of a confirmation.
struct PiggyPayButtons: View {
    let bank: PiggyBank?
    let price: Int
    let pay: (PiggyPlace?) -> Void

    var body: some View {
        let payers = bank?.payers(price) ?? []
        if payers.count > 1 {
            Button("De lo que guardamos nosotros") { pay(.parents) }
            Button("De su alcancía") { pay(.piggy) }
        } else {
            Button("Comprar por \(PiggyText.money(price))") { pay(payers.first) }
        }
    }
}

/// Lays its views one after another and goes on below.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, in: bounds.width).places) {
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> (places: [CGPoint], width: CGFloat, height: CGFloat) {
        var places: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width + 0.5 { (x, y, row) = (0, y + row + spacing, 0) }
            places.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            row = max(row, size.height)
        }
        return (places, widest, y + row)
    }
}

/// The picture of a wish. It gets its colour from the ground up, as the money
/// for it comes in.
struct PiggyPicture: View {
    let store: PiggyStore
    let wish: PiggyWish
    var progress = 1.0
    var side: CGFloat = 120

    var body: some View {
        ZStack {
            if progress < 1 { picture.grayscale(1).opacity(0.28) }
            picture.mask(alignment: .bottom) { Rectangle().frame(height: side * progress) }
        }
        .frame(width: side, height: side)
        .animation(.smooth(duration: 0.8), value: progress)
        .task(id: wish.picture) { await store.loadPicture(of: wish) }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        if let image = wish.picture.flatMap({ store.pictures[$0] }) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: side, height: side)
        } else {
            Text(wish.emoji).font(.system(size: side * 0.74)).frame(width: side, height: side)
        }
    }
}

/// A big button that needs a parent, and says so with a lock.
struct ParentButton: View {
    let title: String
    let symbol: String
    var isProminent = true
    let action: () -> Void

    var body: some View {
        let label = HStack(spacing: 7) {
            Image(systemName: symbol)
            Text(title)
            Image(systemName: "lock.fill").font(.caption2).opacity(0.6).accessibilityHidden(true)
        }
        .font(.headline).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 38)

        Group {
            if isProminent { Button(action: action) { label }.buttonStyle(.glassProminent) } else { Button(action: action) { label }.buttonStyle(.glass) }
        }
        .accessibilityLabel(title).accessibilityHint("Pide Face ID de papá o mamá")
    }
}
