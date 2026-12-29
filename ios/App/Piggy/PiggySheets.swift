import PhotosUI
import SwiftUI

/// An amount made by adding coins and notes, or typed.
struct PiggyAmount: View {
    @Binding var amount: Int
    @ScaledMetric(relativeTo: .largeTitle) private var size = 54
    @FocusState private var isTyping: Bool
    static let limit = 1_000_000

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("$").font(.system(size: size * 0.6, weight: .semibold, design: .rounded)).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("0", text: Binding { amount == 0 ? "" : String(amount) } set: { amount = min(Self.limit, Int($0.filter(\.isNumber).prefix(7)) ?? 0) })
                    .keyboardType(.numberPad).focused($isTyping).font(.system(size: size, weight: .heavy, design: .rounded)).monospacedDigit().fixedSize().accessibilityLabel("Cantidad en pesos")
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if amount > 0 { Button("Borrar cantidad", systemImage: "xmark.circle.fill") { amount = 0 }.labelStyle(.iconOnly).font(.title2).foregroundStyle(.tertiary).frame(width: 44, height: 44) }
            }
            HStack(spacing: 8) {
                ForEach([1, 5, 10], id: \.self) { add($0, in: .circle) }
            }
            HStack(spacing: 8) {
                ForEach([20, 50, 100, 200, 500], id: \.self) { add($0, in: .rect(cornerRadius: 10)) }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Listo") { isTyping = false } } }
        .sensoryFeedback(.impact(weight: .light), trigger: amount)
    }

    private func add(_ value: Int, in shape: some Shape) -> some View {
        let isCoin = value <= 10
        return Button { amount = min(Self.limit, amount + value) } label: {
            Text("+\(value)").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: isCoin ? 52 : .infinity).frame(height: isCoin ? 52 : 44)
                .foregroundStyle(.black.opacity(0.8)).background(Self.color(value).gradient, in: shape)
        }
        .buttonStyle(.pressable).accessibilityLabel("Sumar \(PiggyText.pesos(value))")
    }

    /// Close to the real coins and notes.
    private static func color(_ value: Int) -> Color {
        switch value {
        case 1, 5: Color(red: 0.80, green: 0.84, blue: 0.88)
        case 10: Color(red: 1.00, green: 0.80, blue: 0.27)
        case 20: Color(red: 0.62, green: 0.84, blue: 0.68)
        case 50: Color(red: 0.86, green: 0.70, blue: 0.90)
        case 100: Color(red: 0.98, green: 0.67, blue: 0.62)
        case 200: Color(red: 0.66, green: 0.86, blue: 0.58)
        default: Color(red: 0.60, green: 0.78, blue: 0.96)
        }
    }
}

/// Money going in or out, and where it came from.
struct PiggyMoneySheet: View {
    private struct Reason: Hashable {
        let emoji: String
        let name: String
        static let comingIn = [Reason("👵", "Abuelos"), Reason("🍋", "Vendió algo"), Reason("🎁", "Regalo"), Reason("🎂", "Cumpleaños"), Reason("🧹", "Ayudó en casa"), Reason("🦷", "Ratón"), Reason("⭐️", "Premio")]
        static let goingOut = [Reason("🍬", "Dulces"), Reason("🍦", "Helado"), Reason("🧸", "Juguete"), Reason("📚", "Libro"), Reason("🎟️", "Paseo"), Reason("🎁", "Regalar"), Reason("🫶", "Compartir")]
        init(_ emoji: String, _ name: String) { (self.emoji, self.name) = (emoji, name) }
    }

    let store: PiggyStore
    let child: PiggyChild
    let entry: PiggyEntry?
    let isIn: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var amount: Int
    @State private var emoji: String
    @State private var note: String
    @State private var date: Date
    @State private var key = UUID()
    @State private var isSaving = false
    @State private var isAskingToDelete = false
    @State private var problem: String?

    init(store: PiggyStore, child: PiggyChild, entry: PiggyEntry?, isIn: Bool) {
        (self.store, self.child, self.entry, self.isIn) = (store, child, entry, isIn)
        let first = (isIn ? Reason.comingIn : Reason.goingOut)[0]
        _amount = State(initialValue: abs(entry?.amount ?? 0))
        _emoji = State(initialValue: entry?.emoji ?? first.emoji)
        _note = State(initialValue: entry?.note ?? "")
        _date = State(initialValue: entry?.happenedOn.date ?? .now)
    }

    private var reasons: [Reason] { isIn ? Reason.comingIn : Reason.goingOut }
    /// What it is called when nothing was written.
    private var usualName: String? { reasons.first { $0.emoji == emoji }?.name }
    private var available: Int { (store.bank(of: child)?.balance ?? 0) - (entry?.amount ?? 0) }
    private var isTooMuch: Bool { !isIn && amount > available }

    var body: some View {
        NavigationStack {
            Form {
                Section { PiggyAmount(amount: $amount) } footer: {
                    if isTooMuch { Text("Solo hay \(PiggyText.money(available)).").foregroundStyle(.red) }
                }
                Section(isIn ? "¿De dónde vino?" : "¿En qué se fue?") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 4), spacing: 12) {
                        ForEach(reasons, id: \.self) { reason in
                            Button { emoji = reason.emoji } label: { option(reason.emoji, reason.name, isChosen: emoji == reason.emoji) }.buttonStyle(.pressable)
                        }
                        VStack(spacing: 4) {
                            EmojiField(emoji: Binding { usualName == nil ? emoji : "➕" } set: { emoji = $0 }, size: 56).overlay { Circle().strokeBorder(.tint, lineWidth: usualName == nil ? 3 : 0) }
                            Text("Otro").font(.caption.weight(.medium))
                        }
                    }
                    .padding(.vertical, 6)
                    TextField(usualName ?? "Nota (opcional)", text: $note)
                    DatePicker("Día", selection: $date, in: ...Date.now, displayedComponents: .date)
                }
                if entry != nil {
                    Section { Button("Borrar", role: .destructive) { isAskingToDelete = true }.frame(maxWidth: .infinity) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(entry != nil ? "Movimiento" : isIn ? "Meter dinero" : "Sacar dinero").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                if entry != nil { ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(!isReady) } }
            }
            .safeAreaInset(edge: .bottom) {
                if entry == nil {
                    Button { Task { await save() } } label: {
                        Text(amount == 0 ? "Pon cuánto" : "\(isIn ? "Meter" : "Sacar") \(PiggyText.money(amount))").font(.headline).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.glassProminent).disabled(!isReady).padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .confirmationDialog("¿Borrar este movimiento?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { Task { await run { try await store.delete(entry!) } } }
            }
            .problem("No se pudo guardar", $problem)
        }
        .interactiveDismissDisabled(isSaving)
    }

    private var isReady: Bool { amount > 0 && !isTooMuch && !isSaving }

    private func option(_ emoji: String, _ name: String, isChosen: Bool) -> some View {
        VStack(spacing: 4) {
            Text(emoji).font(.system(size: 30)).frame(width: 56, height: 56)
                .background(isChosen ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                .overlay { Circle().strokeBorder(.tint, lineWidth: isChosen ? 3 : 0) }
            Text(name).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func save() async {
        let signed = isIn ? amount : -amount
        let text = (note.orNil ?? usualName).map { String($0.prefix(80)) }
        await run {
            if var entry {
                (entry.amount, entry.emoji, entry.note, entry.happenedOn) = (signed, emoji, text, Day(date))
                try await store.update(entry)
            } else {
                try await store.add(signed, emoji: emoji, note: text, on: Day(date), key: key, to: child)
            }
        }
    }

    private func run(_ action: () async throws -> Void) async {
        isSaving = true
        defer { isSaving = false }
        do { try await action(); dismiss() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}

/// Something they want: a photo cut out as a sticker, or an emoji, and its price.
struct PiggyWishSheet: View {
    let store: PiggyStore
    let child: PiggyChild
    let wish: PiggyWish?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var price: Int
    @State private var isMain: Bool
    @State private var sticker: (data: Data, image: UIImage)?
    @State private var isCutting = false
    @State private var isNaming = false
    @State private var work: Task<Void, Never>?
    @State private var isTakingPhoto = false
    @State private var picked: PhotosPickerItem?
    @State private var isSaving = false
    /// Saved already, when only its picture failed.
    @State private var savedID: Int?
    @State private var isAskingToDelete = false
    @State private var problem: String?

    init(store: PiggyStore, child: PiggyChild, wish: PiggyWish?) {
        (self.store, self.child, self.wish) = (store, child, wish)
        _name = State(initialValue: wish?.name ?? "")
        _emoji = State(initialValue: wish?.emoji ?? "🧸")
        _price = State(initialValue: wish?.price ?? 0)
        _isMain = State(initialValue: wish?.isMain ?? store.bank(of: child)?.pending.isEmpty ?? true)
        _savedID = State(initialValue: wish?.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { picture.frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(.init()) }
                Section {
                    HStack {
                        TextField(isNaming ? "Viendo qué es" : "¿Qué quiere?", text: $name).font(.title3)
                        if isNaming { ProgressView() }
                    }
                }
                Section("¿Cuánto cuesta?") { PiggyAmount(amount: $price) }
                if wish?.boughtOn == nil {
                    Section { Toggle("Es lo que más quiere", isOn: $isMain) } footer: { Text("Sale primero, con las monedas que le faltan.") }
                }
                if wish != nil { Section { Button("Borrar", role: .destructive) { isAskingToDelete = true }.frame(maxWidth: .infinity) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(wish == nil ? "Algo que quiere" : "Editar").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar", systemImage: "checkmark") { Task { await save() } }.disabled(name.orNil == nil || price <= 0 || isSaving || isCutting) }
            }
            .fullScreenCover(isPresented: $isTakingPhoto) { Camera { use($0) }.ignoresSafeArea() }
            .onChange(of: picked) { _, choice in
                guard let choice else { return }
                picked = nil
                Task {
                    if let data = try? await choice.loadTransferable(type: Data.self), let image = UIImage(data: data) { use(image) } else { problem = "Esa foto no se pudo abrir." }
                }
            }
            .confirmationDialog("¿Borrar \(wish?.name ?? "")?", isPresented: $isAskingToDelete, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { Task { await remove() } }
            } message: { if wish?.boughtOn != nil { Text("El dinero que costó no regresa al frasco.") } }
            .problem("No se pudo guardar", $problem)
        }
        .interactiveDismissDisabled(isSaving)
        .onDisappear { work?.cancel() }
    }

    private var picture: some View {
        VStack(spacing: 12) {
            ZStack {
                if let sticker {
                    Image(uiImage: sticker.image).resizable().scaledToFit()
                } else if isCutting {
                    ProgressView().controlSize(.large)
                } else if let wish, wish.picture != nil {
                    PiggyPicture(store: store, wish: wish, side: 150)
                } else {
                    EmojiField(emoji: $emoji, size: 130)
                }
            }
            .frame(height: 150)
            HStack(spacing: 10) {
                if Camera.isAvailable { Button("Tomar foto", systemImage: "camera") { isTakingPhoto = true } }
                PhotosPicker(selection: $picked, matching: .images) { Label("Elegir foto", systemImage: "photo") }
            }
            .font(.subheadline).buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
        .padding(.vertical, 8)
    }

    private func use(_ image: UIImage) {
        work?.cancel()
        sticker = nil
        isCutting = true
        work = Task {
            let result = await StickerMaker.make(from: image)
            guard !Task.isCancelled else { return }
            isCutting = false
            guard let result, let cut = UIImage(data: result.data) else { return problem = "Esa foto no se pudo recortar. Prueba con otra." }
            sticker = (result.data, cut)
            guard name.orNil == nil else { return }
            isNaming = true
            let suggestion = await store.describe(result.data)
            isNaming = false
            // Whatever the person typed meanwhile wins.
            if !Task.isCancelled, name.orNil == nil, let suggestion { name = String(suggestion.prefix(40)) }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let id = try await store.saveWish(savedID, name: String(name.trimmed.prefix(40)), emoji: emoji, price: price, isMain: isMain, for: child)
            savedID = id ?? savedID
            if let sticker, let savedID { try await store.savePicture(sticker.data, of: savedID) }
            dismiss()
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func remove() async {
        guard let wish else { return }
        isSaving = true
        defer { isSaving = false }
        do { try await store.delete(wish); dismiss() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}
