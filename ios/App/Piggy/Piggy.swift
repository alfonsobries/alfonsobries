import SwiftUI

nonisolated enum PiggyChild: String, Codable, CaseIterable, Identifiable, Sendable {
    case regina, andres

    enum Mood: String, Sendable { case proud, curious }

    var id: String { rawValue }
    var name: String { self == .andres ? "Andrés" : "Regina" }
    var tint: Color { self == .andres ? Color(red: 0.05, green: 0.47, blue: 0.84) : Color(red: 0.83, green: 0.20, blue: 0.47) }
    /// The room its jar stands in.
    var sky: [Color] {
        self == .andres
            ? [Color(red: 0.66, green: 0.88, blue: 1.00), Color(red: 0.38, green: 0.73, blue: 0.97)]
            : [Color(red: 1.00, green: 0.87, blue: 0.93), Color(red: 0.98, green: 0.68, blue: 0.80)]
    }

    /// Its 3D character.
    var model: String { self == .andres ? "boy" : "girl" }

    func face(_ mood: Mood) -> Image { Image("Piggy_\(rawValue)_\(mood.rawValue)") }
}

/// The coins everything is counted with, so a price and the savings can be
/// compared by looking.
nonisolated enum PiggyCoin: Int, CaseIterable, Sendable {
    case hundred = 100, ten = 10, one = 1

    var image: Image { Image("PiggyCoin\(rawValue)") }

    /// Tens while they can be counted. A big amount starts with hundreds.
    static func count(_ amount: Int) -> [PiggyCoin: Int] {
        let amount = max(0, amount)
        guard amount > 1000 else { return [.ten: amount / 10, .one: amount % 10] }
        // Past two hundred coins the jar is full and only the number goes on.
        return [.hundred: min(180, amount / 100), .ten: amount % 100 / 10, .one: amount % 10]
    }

    /// The coin that splits a price into few enough places to look at.
    static func unit(for price: Int) -> PiggyCoin? {
        if price < 10 { return .one }
        if price <= 300 { return .ten }
        return price <= 3000 ? .hundred : nil
    }
}

/// Where the money really is.
nonisolated enum PiggyPlace: String, Codable, CaseIterable, Sendable {
    /// Kept by the parents, who write it down.
    case parents
    /// In the child's own piggy bank at home.
    case piggy

    /// As the child reads it.
    var name: String { self == .parents ? "Con mamá y papá" : "En mi alcancía" }
    /// As a parent reads it.
    var parentName: String { self == .parents ? "Con nosotros" : "En su alcancía" }
    var emoji: String { self == .parents ? "🏠" : "🐷" }
}

nonisolated struct PiggyEntry: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    var amount: Int
    var emoji: String
    var note: String?
    var happenedOn: Day
    var wishId: Int?
    /// Nothing when it was stored on the phone before places existed.
    var place: PiggyPlace?
}

nonisolated struct PiggyWish: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    var name: String
    var emoji: String
    var price: Int
    var isMain: Bool
    /// Changes with every new picture.
    var picture: String?
    var boughtOn: Day?
}

nonisolated struct PiggyBank: Codable, Equatable, Sendable {
    let child: PiggyChild
    var balance: Int
    var entries: [PiggyEntry]
    var wishes: [PiggyWish]

    var pending: [PiggyWish] { wishes.filter { $0.boughtOn == nil } }
    var bought: [PiggyWish] { wishes.filter { $0.boughtOn != nil }.sorted { $0.boughtOn! > $1.boughtOn! } }
    /// What they are saving for: the chosen one, or the closest.
    var dream: PiggyWish? { pending.first(where: \.isMain) ?? pending.min { $0.price < $1.price } }

    func held(_ place: PiggyPlace) -> Int { entries.reduce(0) { $0 + (($1.place ?? .parents) == place ? $1.amount : 0) } }
    /// Until something is kept in the piggy bank, there is only one place.
    var usesPiggy: Bool { entries.contains { $0.place == .piggy } }
    /// New money goes where the last one went.
    var usualPlace: PiggyPlace { entries.first { $0.amount > 0 }?.place ?? .parents }

    /// The places that can pay for it alone. None when it takes both.
    func payers(_ price: Int) -> [PiggyPlace] { PiggyPlace.allCases.filter { held($0) >= price && price > 0 } }

    /// Where the coins have to be taken from.
    func payment(_ price: Int) -> String {
        switch payers(price) {
        case []: "Salen \(PiggyText.money(held(.parents))) de lo que guardan ustedes y \(PiggyText.money(price - held(.parents))) de su alcancía."
        case [.piggy]: "Sale de su alcancía."
        case [.parents]: "Sale de lo que guardan ustedes."
        default: "¿De dónde sale el dinero?"
        }
    }

    func progress(_ wish: PiggyWish) -> Double { PiggyMath.progress(balance, of: wish.price) }
    func missing(for wish: PiggyWish) -> Int { max(0, wish.price - balance) }
}

nonisolated enum PiggyMath {
    static func progress(_ amount: Int, of price: Int) -> Double { price > 0 ? min(1, max(0, Double(amount) / Double(price))) : 1 }

    /// How full each coin of a price is, from the first to the last.
    static func places(price: Int, amount: Int, unit: PiggyCoin) -> [Double] {
        let count = Int((Double(price) / Double(unit.rawValue)).rounded(.up))
        return (0 ..< count).map { index in
            let start = index * unit.rawValue
            let worth = min(unit.rawValue, price - start)
            return min(1, max(0, Double(amount - start) / Double(worth)))
        }
    }
}

/// Something small to weigh against a dream.
nonisolated struct PiggyTreat: Hashable, Identifiable, Sendable {
    var name: String
    var emoji: String
    var price: Int
    /// Whether it is still there tomorrow.
    var lasts = false
    var id: String { emoji + name }

    static let usual: [PiggyTreat] = [
        .init(name: "Dulce", emoji: "🍬", price: 10),
        .init(name: "Paleta", emoji: "🍭", price: 20),
        .init(name: "Chocolate", emoji: "🍫", price: 30),
        .init(name: "Helado", emoji: "🍦", price: 40),
        .init(name: "Globo", emoji: "🎈", price: 50),
        .init(name: "Cochecito", emoji: "🚗", price: 60, lasts: true),
    ]
}

/// What happens to a dream when something else is bought first.
nonisolated struct PiggyChoice: Equatable, Sendable {
    let balance: Int
    let dream: Int
    let treat: Int

    var canBuy: Bool { treat <= balance }
    var missingNow: Int { max(0, dream - balance) }
    var missingAfter: Int { max(0, dream - (balance - treat)) }

    /// Said without their names: "si compras helado" is not how anyone talks.
    func text(treatLasts: Bool) -> String {
        if !canBuy { return "Todavía no te alcanza. Te faltan \(PiggyText.pesos(treat - balance))." }
        let ending = treatLasts ? "" : " Y hoy mismo se acaba."
        if missingAfter == 0 { return "¡Te alcanza para los dos!" }
        if missingNow == 0 { return "Ahorita ya te alcanza para lo que quieres. Si compras esto, te van a faltar \(PiggyText.pesos(missingAfter)).\(ending)" }
        return "Ahorita te faltan \(PiggyText.pesos(missingNow)). Si compras esto, te van a faltar \(PiggyText.pesos(missingAfter)).\(ending)"
    }

    var savingText: String {
        missingNow == 0 ? "¡Ya te alcanza!" : "Tus monedas se quedan en el frasco. Te faltan \(PiggyText.pesos(missingNow)), y cada moneda te acerca."
    }
}

/// What buying one wish does to another one. When there isn't enough yet, it is
/// what happens once there is: buying it takes everything.
nonisolated struct PiggyVersus: Equatable, Sendable {
    let balance: Int
    let price: Int
    let other: Int

    var canBuy: Bool { price <= balance }
    var left: Int { max(0, balance - price) }
    var missingOtherNow: Int { max(0, other - balance) }
    var missingOther: Int { max(0, other - left) }

    var spending: String {
        canBuy ? "Usas \(PiggyText.pesos(price))." : "Primero te falta juntar \(PiggyText.pesos(price - balance))."
    }

    var remaining: String {
        if left > 0 { return "Te quedan \(PiggyText.pesos(left))." }
        return canBuy ? "Ya no te queda dinero." : "Cuando lo compres, ya no te queda dinero."
    }

    var effect: String {
        if missingOther == 0 { return "¡También te alcanza para este!" }
        if left == 0 { return "Para este empiezas otra vez desde cero. Cuesta \(PiggyText.pesos(other))." }
        if missingOtherNow == 0 { return "Para este ya no te alcanza. Te van a faltar \(PiggyText.pesos(missingOther))." }
        return "Para este te van a faltar \(PiggyText.pesos(missingOther)). Ahorita te faltan \(PiggyText.pesos(missingOtherNow))."
    }
}

/// Amounts written the way they are said.
nonisolated enum PiggyText {
    static func pesos(_ amount: Int) -> String { amount == 1 ? "1 peso" : "\(amount.formatted(.number.locale(Format.locale))) pesos" }
    static func money(_ amount: Int) -> String { Format.money(Double(amount), cents: false) }
}

/// The children's banks, shared live between both parents' phones.
@Observable
final class PiggyStore {
    private nonisolated struct Answer: Codable, Sendable {
        let savedWishId: Int?
        let banks: [PiggyBank]
    }

    private(set) var banks: [PiggyBank]?
    private(set) var failure: String?
    private(set) var pictures: [String: UIImage] = [:]

    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private let folder: URL
    /// Counts the writes, so a read that began before one can't undo it.
    @ObservationIgnored private var writes = 0

    init(api: API, realtime: Realtime, cache: DiskCache) {
        self.api = api
        self.cache = cache
        folder = cache.folder("piggy")
        banks = cache.read([PiggyBank].self, "piggy")
        realtime.subscribe("private-piggy")
        _ = realtime.listen { [weak self] message in
            if message.event == "piggy.changed" { Task { await self?.refresh() } }
        }
    }

    func bank(of child: PiggyChild) -> PiggyBank? { banks?.first { $0.child == child } }

    func refresh() async {
        let writes = writes
        do {
            let fresh: Answer = try await api.get("piggy")
            guard writes == self.writes else { return }
            show(fresh)
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The key makes a second try of the same movement count once. Without a
    /// place, money goes out of both when neither has enough.
    func add(_ amount: Int, emoji: String, note: String?, on day: Day = Day(.now), place: PiggyPlace?, key: UUID, to child: PiggyChild) async throws {
        try await write("POST", "piggy/\(child.rawValue)/entries", Self.body(amount, emoji, note, day, place).merging(["key": .string(key.uuidString)]) { $1 })
    }

    func update(_ entry: PiggyEntry) async throws {
        try await write("PUT", "piggy/entries/\(entry.id)", Self.body(entry.amount, entry.emoji, entry.note, entry.happenedOn, entry.place))
    }

    func delete(_ entry: PiggyEntry) async throws { try await write("DELETE", "piggy/entries/\(entry.id)") }

    /// Answers with its id, for the picture that goes with it.
    func saveWish(_ id: Int?, name: String, emoji: String, price: Int, isMain: Bool, for child: PiggyChild) async throws -> Int? {
        let body: [String: JSON] = ["name": .string(name), "emoji": .string(emoji), "price": .int(price), "is_main": .bool(isMain)]
        return try await write(id == nil ? "POST" : "PUT", id.map { "piggy/wishes/\($0)" } ?? "piggy/\(child.rawValue)/wishes", body)
    }

    func savePicture(_ png: Data, of wish: Int) async throws {
        writes += 1
        let fresh: Answer = try await api.upload("piggy/wishes/\(wish)/picture", file: png, type: "image/png", named: "picture.png")
        writes += 1
        show(fresh)
    }

    func delete(_ wish: PiggyWish) async throws { try await write("DELETE", "piggy/wishes/\(wish.id)") }
    func buy(_ wish: PiggyWish, from place: PiggyPlace?, key: UUID) async throws {
        try await write("POST", "piggy/wishes/\(wish.id)/buy", ["key": .string(key.uuidString)].merging(Self.place(place)) { $1 })
    }

    /// What the thing in a picture is called.
    func describe(_ png: Data) async -> String? {
        nonisolated struct Suggestion: Decodable, Sendable { let name: String? }
        guard let path = try? await Upload.image(png, png: true, with: api) else { return nil }
        let suggestion: Suggestion? = try? await api.send("POST", "box-items/describe", ["image_path": .string(path)])
        return suggestion?.name
    }

    func loadPicture(of wish: PiggyWish) async {
        guard let name = wish.picture, pictures[name] == nil else { return }
        let file = folder.appending(path: "\(name).png")
        let stored = try? Data(contentsOf: file)
        guard let data = if let stored { stored } else { try? await api.data("GET", "piggy/wishes/\(wish.id)/picture") } else { return }
        if stored == nil { try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        pictures[name] = ImageStore.decode(data, side: 220)
    }

    private static func body(_ amount: Int, _ emoji: String, _ note: String?, _ day: Day, _ place: PiggyPlace?) -> [String: JSON] {
        ["amount": .int(amount), "emoji": .string(emoji), "note": JSON(note), "happened_on": .string(day.text)].merging(Self.place(place)) { $1 }
    }

    private static func place(_ place: PiggyPlace?) -> [String: JSON] { place.map { ["place": .string($0.rawValue)] } ?? [:] }

    @discardableResult
    private func write(_ method: String, _ path: String, _ body: [String: JSON] = [:]) async throws -> Int? {
        writes += 1
        let fresh: Answer = try await api.send(method, path, body)
        writes += 1
        show(fresh)
        return fresh.savedWishId
    }

    private func show(_ fresh: Answer) {
        banks = fresh.banks
        failure = nil
        cache.write(fresh.banks, "piggy")
        dropOldPictures()
    }

    private func dropOldPictures() {
        let used = Set((banks ?? []).flatMap(\.wishes).compactMap(\.picture))
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !used.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        pictures = pictures.filter { used.contains($0.key) }
    }
}
