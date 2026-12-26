import Foundation

/// What a document says, named like the forms that ask for it.
nonisolated enum WalletField: String, CaseIterable, Identifiable, Sendable {
    case number
    case electorKey = "elector_key"
    case expiresOn = "expires_on"
    case issuedOn = "issued_on"
    case controlNumber = "control_number"
    case passportNumber = "passport_number"
    case kind = "class"
    case curp, cic, ocr, section, name
    case birthDate = "birth_date"
    case birthPlace = "birth_place"
    case nationality, address, authority, entries, annotation
    case issuingPost = "issuing_post"
    case registeredIn = "registered_in"
    case registeredOn = "registered_on"
    case actNumber = "act_number"
    case electronicID = "electronic_id"
    case registryOffice = "registry_office"
    case municipality, book, spouses, regime

    var id: String { rawValue }
    var isDate: Bool { [.expiresOn, .issuedOn, .birthDate, .registeredOn].contains(self) }
    /// Codes: capitals and no autocorrection.
    var isCode: Bool { [.number, .electorKey, .controlNumber, .passportNumber, .entries, .kind, .curp, .cic, .ocr, .section, .actNumber, .electronicID, .registryOffice, .book].contains(self) }

    /// What it is called on that document, where a visa has three numbers.
    func label(on kind: WalletDocument.Kind) -> String { self == .number && kind == .visa ? "Número de visa" : label }

    /// Where to find it, for the ones that get mixed up.
    func hint(on kind: WalletDocument.Kind) -> String {
        guard kind == .visa else { return "Sin dato" }
        return switch self {
        case .number: "El rojo, abajo a la derecha"
        case .controlNumber: "No es el número de visa"
        case .passportNumber: "El pasaporte donde está pegada"
        case .entries: "M si son múltiples"
        case .kind: "B1/B2 si es de turista"
        case .issuingPost: "Consulado que la dio"
        default: "Sin dato"
        }
    }

    var label: String {
        switch self {
        case .number: "Número"
        case .electorKey: "Clave de elector"
        case .expiresOn: "Vence"
        case .issuedOn: "Expedición"
        case .controlNumber: "Número de control"
        case .passportNumber: "Número de pasaporte"
        case .entries: "Entradas"
        case .annotation: "Anotación"
        case .kind: "Tipo"
        case .curp: "CURP"
        case .cic: "CIC"
        case .ocr: "OCR o identificador"
        case .section: "Sección"
        case .name: "Nombre como aparece"
        case .birthDate: "Nacimiento"
        case .birthPlace: "Lugar de nacimiento"
        case .nationality: "Nacionalidad"
        case .address: "Domicilio"
        case .authority: "Autoridad que expide"
        case .issuingPost: "Lugar de expedición"
        case .registeredIn: "Entidad de registro"
        case .registeredOn: "Fecha de registro"
        case .actNumber: "Número de acta"
        case .electronicID: "Identificador electrónico"
        case .registryOffice: "Oficialía o juzgado"
        case .municipality: "Municipio o delegación"
        case .book: "Libro"
        case .spouses: "Contrayentes"
        case .regime: "Régimen patrimonial"
        }
    }
}

nonisolated struct WalletDocument: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case passport, visa, ine, curp, birth, license, marriage
        var id: String { rawValue }

        var name: String {
            switch self {
            case .passport: "Pasaporte"
            case .visa: "Visa"
            case .ine: "INE"
            case .curp: "CURP"
            case .birth: "Acta de nacimiento"
            case .marriage: "Acta de matrimonio"
            case .license: "Licencia"
            }
        }

        var fields: [WalletField] {
            switch self {
            case .passport: [.number, .expiresOn, .issuedOn, .name, .birthDate, .birthPlace, .nationality, .curp, .authority]
            case .visa: [.number, .expiresOn, .issuedOn, .issuingPost, .kind, .entries, .controlNumber, .passportNumber, .name, .birthDate, .nationality, .annotation]
            case .ine: [.electorKey, .expiresOn, .curp, .cic, .ocr, .section, .name, .birthDate, .address]
            case .curp: [.curp, .name, .birthDate, .registeredIn]
            case .birth: [.actNumber, .electronicID, .curp, .name, .birthDate, .birthPlace, .registeredOn, .registeredIn, .municipality, .registryOffice, .book]
            case .marriage: [.actNumber, .electronicID, .spouses, .regime, .registeredOn, .registeredIn, .municipality, .registryOffice, .book]
            case .license: [.number, .expiresOn, .issuedOn, .kind, .name, .birthDate, .authority]
            }
        }
    }

    enum Holder: String, Codable, CaseIterable, Identifiable, Sendable {
        case alfonso, saida, regina, andres
        /// What belongs to all of them.
        case family
        var id: String { rawValue }
        var name: String {
            switch self {
            case .andres: "Andrés"
            case .family: "Familia"
            default: rawValue.capitalized
            }
        }

        var kinds: [Kind] { Kind.allCases.filter { ($0 == .marriage) == (self == .family) } }

        /// Whoever holds the phone first, then the other parent, then the children.
        static func ordered(for me: Person.Member?) -> [Holder] {
            allCases.filter { $0.rawValue == me?.rawValue } + allCases.filter { $0.rawValue != me?.rawValue }
        }
    }

    struct Extra: Codable, Hashable, Sendable {
        var label: String
        var value: String
    }

    struct File: Codable, Hashable, Identifiable, Sendable {
        let id: Int
        let mimeType: String
        var isPDF: Bool { mimeType == "application/pdf" }
        var ending: String { switch mimeType { case "application/pdf": "pdf"; case "image/png": "png"; default: "jpg" } }
    }

    let id: Int
    let kind: Kind
    let holder: Holder
    var fields: [String: String]
    var extras: [Extra]
    var files: [File]

    subscript(field: WalletField) -> String? { fields[field.rawValue] }

    var title: String { holder == .family ? kind.name : "\(kind.name) de \(holder.name)" }
    /// The one that is asked for the most.
    var mainField: WalletField {
        switch kind {
        case .ine: .electorKey
        case .curp: .curp
        case .birth, .marriage: .actNumber
        default: .number
        }
    }
    var isEmpty: Bool { fields.isEmpty && extras.isEmpty && files.isEmpty }
    /// How long it has left, when that matters: a license is only kept to be sent.
    var expiry: WalletExpiry? {
        guard kind != .license else { return nil }
        return self[.expiresOn].map { WalletExpiry(day: Day($0), isQuickToRenew: kind == .ine) }
    }

    /// The name a scan carries when it is sent.
    func fileName(of file: File) -> String {
        let index = files.firstIndex(of: file) ?? 0
        return (index == 0 ? title : "\(title) \(index + 1)") + ".\(file.ending)"
    }
}

/// The documents the API answers with, without the kinds this version doesn't know.
nonisolated struct WalletList: Decodable, Sendable {
    let documents: [WalletDocument]

    private struct Item: Decodable {
        private enum CodingKeys: CodingKey { case kind }
        let document: WalletDocument?

        init(from decoder: Decoder) throws {
            let kind = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .kind)
            document = WalletDocument.Kind(rawValue: kind) == nil ? nil : try WalletDocument(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        documents = try decoder.singleValueContainer().decode([Item].self).compactMap(\.document)
    }
}

nonisolated extension Sequence<WalletDocument> {
    /// Any of a person's documents that says it is enough: it is the same in all.
    func birthDate(of holder: WalletDocument.Holder) -> String? {
        lazy.filter { $0.holder == holder }.compactMap { $0[.birthDate] }.first
    }
}

/// How long a document has left, in calendar days.
nonisolated struct WalletExpiry: Equatable, Sendable {
    enum Level: Comparable, Sendable { case fine, soon, near, urgent, expired }

    let day: Day
    /// Nothing to worry about until the last three months.
    var isQuickToRenew = false

    func daysLeft(from today: Day = Day(.now)) -> Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: today.date), to: Calendar.current.startOfDay(for: day.date)).day ?? 0
    }

    private func monthsLeft(from today: Day) -> Int {
        Calendar.current.dateComponents([.month], from: Calendar.current.startOfDay(for: today.date), to: Calendar.current.startOfDay(for: day.date)).month ?? 0
    }

    func level(from today: Day = Day(.now)) -> Level {
        if day < today { return .expired }
        func reached(_ months: Int) -> Bool {
            guard let start = Calendar.current.date(byAdding: .month, value: -months, to: day.date) else { return false }
            return Day(start) <= today
        }
        if reached(3) { return .urgent }
        if isQuickToRenew { return .fine }
        return reached(6) ? .near : reached(12) ? .soon : .fine
    }

    func text(from today: Day = Day(.now)) -> String {
        let days = daysLeft(from: today)
        switch days {
        case ..<(-1): return "Venció hace \(Self.span(days: -days, months: -monthsLeft(from: today)))"
        case -1: return "Venció ayer"
        case 0: return "Vence hoy"
        case 1: return "Vence mañana"
        default: return "Vence en \(Self.span(days: days, months: monthsLeft(from: today)))"
        }
    }

    private static func span(days: Int, months: Int) -> String {
        if days < 45 { return "\(days) días" }
        if months < 12 { return months <= 1 ? "un mes" : "\(months) meses" }
        return months < 24 ? "un año" : "\(months / 12) años"
    }
}

/// The ways forms ask for a date.
nonisolated enum WalletDate: CaseIterable, Sendable {
    case dayFirst, monthFirst, yearFirst, written

    func text(_ day: Day) -> String {
        let parts = day.text.split(separator: "-").map(String.init)
        guard parts.count == 3, let month = Int(parts[1]), (1 ... 12).contains(month) else { return day.text }
        let names = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        return switch self {
        case .dayFirst: "\(parts[2])/\(parts[1])/\(parts[0])"
        case .monthFirst: "\(parts[1])/\(parts[2])/\(parts[0])"
        case .yearFirst: day.text
        case .written: "\(parts[2]) \(names[month - 1]) \(parts[0])"
        }
    }

    var name: String {
        switch self {
        case .dayFirst: "Día primero"
        case .monthFirst: "Mes primero"
        case .yearFirst: "Año primero"
        case .written: "En inglés"
        }
    }
}

/// The family's documents, kept on the phone too: they are needed most where
/// there is no signal.
@Observable
final class WalletStore {
    private(set) var documents: [WalletDocument]?
    private(set) var failure: String?
    /// Scans already on the phone.
    private(set) var stored: Set<Int> = []
    var problem: String?

    let me: Person.Member?
    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private let folder: URL
    /// Counts the writes, so a read that began before one can't undo it.
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private var downloads: [Int: Task<URL, Error>] = [:]

    init(api: API, realtime: Realtime, cache: DiskCache, me: Person.Member?) {
        self.api = api
        self.cache = cache
        self.me = me
        folder = cache.folder("wallet")
        documents = cache.read([WalletDocument].self, "wallet")
        findStored()
        realtime.subscribe("private-wallet")
        _ = realtime.listen { [weak self] message in
            if message.event == "wallet.changed" { Task { await self?.refresh() } }
        }
    }

    func document(_ id: Int) -> WalletDocument? { documents?.first { $0.id == id } }

    func documents(of holder: WalletDocument.Holder) -> [WalletDocument] {
        let order = WalletDocument.Kind.allCases
        return (documents ?? []).filter { $0.holder == holder }.sorted { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }
    }

    func birthDate(of holder: WalletDocument.Holder) -> String? { documents(of: holder).birthDate(of: holder) }

    /// What expires within a year, the closest first.
    var expiring: [WalletDocument] {
        (documents ?? []).filter { ($0.expiry?.level() ?? .fine) != .fine }.sorted { $0.expiry!.day < $1.expiry!.day }
    }

    /// Scans that would not open without a connection.
    var missingScans: Int { (documents ?? []).flatMap(\.files).count { !stored.contains($0.id) } }

    func missing(for holder: WalletDocument.Holder) -> [WalletDocument.Kind] {
        let there = documents(of: holder).map(\.kind)
        return holder.kinds.filter { !there.contains($0) }
    }

    func refresh() async {
        // A locked phone can't read them; the first try may have been then.
        if documents == nil { documents = cache.read([WalletDocument].self, "wallet") }
        let writes = writes
        do {
            let fresh: WalletList = try await api.get("wallet")
            guard writes == self.writes else { return }
            show(fresh.documents)
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    @discardableResult
    func add(_ kind: WalletDocument.Kind, of holder: WalletDocument.Holder) async throws -> Int? {
        try await write { try await $0.send("POST", "wallet/documents", ["kind": .string(kind.rawValue), "holder": .string(holder.rawValue)]) }
        return documents?.first { $0.kind == kind && $0.holder == holder }?.id
    }

    func save(_ id: Int, fields: [WalletField: String], extras: [WalletDocument.Extra]) async throws {
        let body: [String: JSON] = [
            "fields": .object(Dictionary(uniqueKeysWithValues: fields.compactMap { key, value in value.orNil.map { (key.rawValue, .string($0)) } })),
            "extras": .array(extras.map { .object(["label": .string($0.label.trimmed), "value": .string($0.value.trimmed)]) }),
        ]
        try await write { try await $0.send("PUT", "wallet/documents/\(id)", body) }
    }

    func remove(_ id: Int) async throws { try await write { try await $0.send("DELETE", "wallet/documents/\(id)") } }

    func attach(_ scan: WalletScan, to id: Int, replacing: Bool) async throws {
        try await write {
            try await $0.upload("wallet/documents/\(id)/files", file: scan.data, type: scan.type, named: scan.type == "application/pdf" ? "scan.pdf" : "scan.jpg", fields: replacing ? ["replace": "1"] : [:])
        }
    }

    func remove(_ file: WalletDocument.File) async throws { try await write { try await $0.send("DELETE", "wallet/files/\(file.id)") } }

    // MARK: Scans

    /// Where a scan is on the phone, once it is there.
    func url(of file: WalletDocument.File, in document: WalletDocument) -> URL? {
        stored.contains(file.id) ? place(of: file, in: document) : nil
    }

    func download(_ file: WalletDocument.File, in document: WalletDocument) async throws -> URL {
        if let url = url(of: file, in: document) { return url }
        if let running = downloads[file.id] { return try await running.value }
        let target = place(of: file, in: document)
        let task = Task { [api] in
            let data = try await api.data("GET", "wallet/files/\(file.id)", timeout: 90)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: [.atomic, .completeFileProtection])
            return target
        }
        downloads[file.id] = task
        defer { downloads[file.id] = nil }
        let url = try await task.value
        stored.insert(file.id)
        return url
    }

    private func place(of file: WalletDocument.File, in document: WalletDocument) -> URL {
        folder.appending(path: "\(file.id)", directoryHint: .isDirectory).appending(path: document.fileName(of: file))
    }

    private func findStored() {
        var found: Set<Int> = []
        for document in documents ?? [] {
            for file in document.files where FileManager.default.fileExists(atPath: place(of: file, in: document).path(percentEncoded: false)) { found.insert(file.id) }
        }
        stored = found
    }

    /// Drops the scans that no longer exist and brings the new ones.
    private func syncScans() {
        let documents = documents ?? []
        let current = Set(documents.flatMap(\.files).map { String($0.id) })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [] where !current.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        findStored()
        Task {
            for document in documents {
                for file in document.files where !stored.contains(file.id) { _ = try? await download(file, in: document) }
            }
        }
    }

    private func write(_ change: (API) async throws -> WalletList) async throws {
        writes += 1
        let fresh = try await change(api)
        writes += 1
        show(fresh.documents)
    }

    private func show(_ fresh: [WalletDocument]) {
        documents = fresh
        failure = nil
        cache.write(fresh, "wallet", protection: .completeFileProtection)
        syncScans()
        Spotlight.index(fresh)
    }
}
