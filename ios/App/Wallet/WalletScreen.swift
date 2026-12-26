import SwiftUI

/// Everyone's documents, stacked like in a wallet. The number that is asked for
/// the most is one touch away from here.
struct WalletScreen: View {
    @Bindable var store: WalletStore
    @Environment(Router.self) private var router
    @State private var path: [Int] = []
    @Namespace private var namespace

    private var holders: [WalletDocument.Holder] { WalletDocument.Holder.ordered(for: store.me) }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let documents = store.documents {
                    if documents.isEmpty { welcome } else { stacks }
                } else if let failure = store.failure {
                    FailureView(message: failure) { await store.refresh() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Wallet")
            .toolbar {
                CloseAppButton()
                if store.documents != nil, holders.contains(where: { !store.missing(for: $0).isEmpty }) {
                    ToolbarItem(placement: .topBarTrailing) { Menu("Agregar documento", systemImage: "plus") { additions } }
                }
            }
            .navigationDestination(for: Int.self) { id in
                WalletDocumentScreen(store: store, id: id).navigationTransition(.zoom(sourceID: id, in: namespace))
            }
        }
        .problem("No se pudo", $store.problem)
        .task { await store.refresh() }
        .task(id: router.walletDocumentID) { await openLinked() }
    }

    private var stacks: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if store.failure != nil { StaleBanner() }
                ForEach(holders) { holder in
                    let documents = store.documents(of: holder)
                    if !documents.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ViewThatFits(in: .horizontal) {
                                HStack { heading(holder) }
                                VStack(alignment: .leading, spacing: 8) { heading(holder) }
                            }
                            VStack(spacing: -WalletCard.overlap) {
                                ForEach(documents) { document in
                                    WalletCard(document: document, isLast: document == documents.last)
                                        .contentShape(.rect)
                                        .onTapGesture { path = [document.id] }
                                        .accessibilityAction { path = [document.id] }
                                        .contextMenu { actions(for: document) }
                                        .matchedTransitionSource(id: document.id, in: namespace) { $0.clipShape(.rect(cornerRadius: WalletCard.radius, style: .continuous)) }
                                }
                            }
                        }
                    }
                }
                offline
            }
            .padding(.horizontal, 16).padding(.bottom, 28)
        }
        .refreshable { await store.refresh() }
    }

    private var offline: some View {
        let missing = store.missingScans
        return Label {
            Text(missing == 0 ? "Guardado en este iPhone. Se abre sin conexión." : missing == 1 ? "Falta guardar un escaneo en este iPhone." : "Faltan \(missing) escaneos por guardar en este iPhone.")
        } icon: { Image(systemName: missing == 0 ? "checkmark.circle" : "arrow.down.circle") }
            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func heading(_ holder: WalletDocument.Holder) -> some View {
        Text(holder.name).font(.title2.weight(.bold)).fixedSize().accessibilityAddTraits(.isHeader)
        if let date = store.birthDate(of: holder) {
            Spacer(minLength: 8)
            WalletBirthDate(holder: holder, day: Day(date)).fixedSize()
        }
    }

    @ViewBuilder private func actions(for document: WalletDocument) -> some View {
        ForEach(document.kind.fields.filter { document[$0] != nil }) { field in
            let value = document[field]!
            let text = field.isDate ? WalletDate.dayFirst.text(Day(value)) : value
            Button { WalletClipboard.copy(text) } label: { Text("Copiar \(field.label(on: document.kind).lowercasedFirst)"); Text(text) }
        }
        let urls = document.files.compactMap { store.url(of: $0, in: document) }
        if !urls.isEmpty { ShareLink(items: urls) { Label("Enviar escaneo", systemImage: "square.and.arrow.up") } }
    }

    private var additions: some View {
        ForEach(holders) { holder in
            let missing = store.missing(for: holder)
            if !missing.isEmpty {
                Menu(holder.name) {
                    ForEach(missing) { kind in Button(kind.name, systemImage: kind.symbol) { Task { await add(kind, of: holder) } } }
                }
            }
        }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label { Text("Los documentos de todos") } icon: { AppIcon(app: .wallet, size: 96) }
        } description: {
            Text("Guarda pasaportes, visas y credenciales. Copias sus números con un toque y les avisa a los dos antes de que venzan.")
        } actions: {
            Menu { additions } label: { Text("Agregar documento").font(.headline).frame(minWidth: 170, minHeight: 34) }.buttonStyle(.glassProminent)
        }
    }

    private func add(_ kind: WalletDocument.Kind, of holder: WalletDocument.Holder) async {
        do { if let id = try await store.add(kind, of: holder) { path = [id] } } catch { store.problem = error.localizedDescription }
    }

    private func openLinked() async {
        guard let id = router.walletDocumentID else { return }
        router.walletDocumentID = nil
        if store.document(id) == nil { await store.refresh() }
        if store.document(id) != nil { path = [id] } else { store.problem = "Ese documento ya no está en la wallet." }
    }
}

/// Someone's birth date, day first. Held down, it offers the other ways of
/// writing it.
private struct WalletBirthDate: View {
    let holder: WalletDocument.Holder
    let day: Day
    @State private var copies = 0
    @State private var isDone = false

    var body: some View {
        let text = WalletDate.dayFirst.text(day)
        Menu {
            WalletDateFormats(day: day) { copy($0) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "birthday.cake.fill").foregroundStyle(.secondary)
                Text(text).monospacedDigit()
                Image(systemName: isDone ? "checkmark" : "doc.on.doc").foregroundStyle(isDone ? .green : .secondary).contentTransition(.symbolEffect(.replace))
            }
            .font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color(.secondarySystemGroupedBackground), in: .capsule).contentShape(.capsule)
        } primaryAction: { copy(text) }
            .buttonStyle(.pressable)
            .accessibilityLabel("Copiar nacimiento de \(holder.name), \(text)")
            .animation(.snappy, value: isDone)
            .sensoryFeedback(.success, trigger: copies)
            .task(id: copies) {
                guard copies > 0 else { return }
                isDone = true
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { isDone = false }
            }
    }

    private func copy(_ text: String) {
        WalletClipboard.copy(text)
        copies += 1
        AccessibilityNotification.Announcement("Copiado").post()
    }
}

struct WalletCard: View {
    static let radius: CGFloat = 22
    static let overlap: CGFloat = 22

    let document: WalletDocument
    var isLast = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let value = document[document.mainField]
        HStack(spacing: 14) {
            if !typeSize.isAccessibilitySize { Image(systemName: document.kind.symbol).font(.title3).frame(width: 30).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { heading }
                    VStack(alignment: .leading, spacing: 4) { heading }
                }
                if let value {
                    Text(value).font(.system(.title3, design: .monospaced, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                } else {
                    Text(document.files.isEmpty ? "Sin datos todavía" : "Solo el escaneo").font(.body).opacity(0.75)
                }
            }
            Spacer(minLength: 0)
            // The copy button goes on top of this, to stay a button of its own.
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(value == nil ? 0.7 : 0).frame(width: 44)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .overlay(alignment: .trailing) {
            if let value { WalletCopyButton(label: "\(document.mainField.label(on: document.kind).lowercasedFirst), \(document.title)", text: value, tint: .white).background(.white.opacity(0.18), in: .circle) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
        .frame(minHeight: 72)
        .padding(.bottom, isLast ? 0 : Self.overlap)
        .background {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(.linearGradient(colors: document.kind.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(.linearGradient(colors: [.white.opacity(0.45), .white.opacity(0.03)], startPoint: .top, endPoint: .center)) }
                .shadow(color: .black.opacity(0.22), radius: 7, y: -1)
        }
    }

    @ViewBuilder private var heading: some View {
        Text(document.kind.name).font(.subheadline.weight(.semibold)).opacity(0.85).fixedSize()
        if let expiry = document.expiry, expiry.level() != .fine { pill(expiry) }
    }

    private func pill(_ expiry: WalletExpiry) -> some View {
        let level = expiry.level()
        return Text(expiry.text()).font(.caption.weight(.bold)).fixedSize()
            .foregroundStyle(level >= .urgent ? .white : .black).padding(.horizontal, 8).padding(.vertical, 3)
            .background(level >= .urgent ? Color(red: 0.80, green: 0.10, blue: 0.12) : level.color, in: .capsule)
    }
}

nonisolated extension String {
    /// Acronyms stay as they are.
    var lowercasedFirst: String {
        let word = prefix { !$0.isWhitespace }
        return word.count > 1 && word == word.uppercased() ? self : prefix(1).lowercased() + dropFirst()
    }
}
