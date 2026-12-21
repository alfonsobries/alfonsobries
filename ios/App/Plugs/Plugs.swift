import CoreImage.CIFilterBuiltins
import SwiftUI

nonisolated struct Plug: Codable, Identifiable, Equatable, Sendable {
    struct Timer: Codable, Equatable, Sendable {
        let on: Bool
        let at: Date
    }

    /// On, off, or both as a range. One that ends before it starts ends the next day.
    struct Rule: Codable, Identifiable, Equatable, Sendable {
        var id: Int
        /// 0 is Monday.
        var weekdays: Set<Int>
        var onMinute: Int?
        var offMinute: Int?
        var isEnabled: Bool

        /// The next time it switches on or off, looking a week ahead.
        func next(on: Bool, after now: Date, calendar: Calendar = .current) -> Timer? {
            guard isEnabled else { return nil }
            var edges: [Timer] = []
            for ahead in -1 ... 7 {
                guard let day = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now)),
                      weekdays.contains((calendar.component(.weekday, from: day) + 5) % 7) else { continue }
                if let onMinute, let at = Self.at(onMinute, day, calendar) { edges.append(Timer(on: true, at: at)) }
                if let offMinute {
                    let isNextDay = onMinute.map { offMinute < $0 } ?? false
                    if let end = calendar.date(byAdding: .day, value: isNextDay ? 1 : 0, to: day), let at = Self.at(offMinute, end, calendar) { edges.append(Timer(on: false, at: at)) }
                }
            }
            return edges.filter { $0.at > now && $0.on == on }.min { $0.at < $1.at }
        }

        private static func at(_ minute: Int, _ day: Date, _ calendar: Calendar) -> Date? {
            calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
        }
    }

    let id: String
    let name: String
    var online: Bool
    var isOn: Bool
    var watts: Double?
    var icon: String?
    var offWhenAway: Bool
    /// The parent whose leaving counts; everyone when missing.
    var awayMember: String?
    var timer: Timer?
    var rules: [Rule]

    /// Whose leaving switches it off.
    enum Leaving: Hashable, CaseIterable, Sendable {
        case nobody, alfonso, saida, everyone

        var member: Person.Member? {
            switch self {
            case .alfonso: .alfonso
            case .saida: .saida
            case .nobody, .everyone: nil
            }
        }

        var name: String {
            switch self {
            case .nobody: "No apagar"
            case .everyone: "Los dos"
            case .alfonso, .saida: member?.name ?? ""
            }
        }

        var detail: String {
            switch self {
            case .nobody: "Se queda como esté."
            case .everyone: "Se apaga cuando no queda nadie, y vuelve a prenderse al llegar alguien si estaba prendido."
            case .alfonso, .saida: "Se apaga 5 minutos después de que sale \(name), y vuelve a prenderse a su regreso si estaba prendido."
            }
        }
    }

    var leaving: Leaving {
        guard offWhenAway else { return .nobody }
        return Leaving.allCases.first { $0.member != nil && $0.member?.rawValue == awayMember } ?? .everyone
    }

    /// What changes next by itself: the timer or an hour that switches it to
    /// the other state.
    func next(after now: Date) -> Timer? {
        ([timer].compactMap(\.self) + rules.compactMap { $0.next(on: !isOn, after: now) }).filter { $0.at > now && $0.on != isOn }.min { $0.at < $1.at }
    }
}

/// The home's plugs. A switch shows at once and goes back if the plug refuses.
@Observable
final class PlugStore {
    private nonisolated struct Overview: Codable, Sendable {
        let isLinked: Bool
        var plugs: [Plug]
    }

    private(set) var plugs: [Plug] = []
    /// Unknown until the first answer.
    private(set) var isLinked: Bool?
    private(set) var isStale = false
    private(set) var failure: String?
    var problem: String?

    @ObservationIgnored private let api: API
    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var wanted: [String: Bool] = [:]
    @ObservationIgnored private var switching: Set<String> = []
    /// Goes up with every change, so an answer from before it is not shown.
    @ObservationIgnored private var changes = 0

    init(api: API, cache: DiskCache) {
        self.api = api
        self.cache = cache
        if let saved = cache.read(Overview.self, "plugs") {
            plugs = saved.plugs
            isLinked = saved.isLinked
            isStale = true
        }
    }

    var onCount: Int { plugs.count { $0.isOn && $0.online } }
    func plug(_ id: String) -> Plug? { plugs.first { $0.id == id } }

    func refresh() async {
        let before = changes
        do {
            let overview: Overview = try await api.get("plugs")
            failure = nil
            isStale = false
            guard changes == before, switching.isEmpty else { return }
            keep(overview)
        } catch is CancellationError {
        } catch {
            isStale = true
            failure = error.localizedDescription
        }
    }

    private func keep(_ overview: Overview) {
        if plugs != overview.plugs { plugs = overview.plugs }
        if isLinked != overview.isLinked { isLinked = overview.isLinked }
        cache.write(overview, "plugs")
    }

    // MARK: - Switching

    func turn(_ id: String, on: Bool) {
        guard let index = plugs.firstIndex(where: { $0.id == id }), plugs[index].online else { return }
        changes += 1
        plugs[index].isOn = on
        wanted[id] = on
        guard switching.insert(id).inserted else { return }
        Task { await settle(id, from: !on) }
    }

    func turnAllOff() { plugs.filter { $0.isOn && $0.online }.forEach { turn($0.id, on: false) } }

    /// Sends the last thing asked for, however many taps came meanwhile.
    private func settle(_ id: String, from start: Bool) async {
        var confirmed = start
        defer {
            switching.remove(id)
            changes += 1
        }
        while let on = wanted.removeValue(forKey: id) {
            guard on != confirmed else { continue }
            do {
                let fresh: Plug = try await api.send("PATCH", "plugs/\(id)", ["is_on": .bool(on)])
                confirmed = on
                if wanted[id] == nil { replace(fresh) }
            } catch {
                wanted[id] = nil
                if let index = plugs.firstIndex(where: { $0.id == id }) { plugs[index].isOn = confirmed }
                problem = error.localizedDescription
            }
        }
    }

    // MARK: - Settings

    func setIcon(_ id: String, _ icon: String) async { await update(id, ["icon": .string(icon)]) }
    func setLeaving(_ id: String, _ leaving: Plug.Leaving) async {
        await update(id, ["off_when_away": .bool(leaving != .nobody), "away_member": JSON(leaving.member?.rawValue)])
    }
    func setTimer(_ id: String, minutes: Int, on: Bool) async { await update(id, ["timer": ["minutes": .int(minutes), "on": .bool(on)]]) }
    func cancelTimer(_ id: String) async { await update(id, ["timer": .null]) }

    private func update(_ id: String, _ body: [String: JSON]) async {
        do {
            let fresh: Plug = try await api.send("PATCH", "plugs/\(id)", body)
            changes += 1
            replace(fresh)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Adds it when its id is 0. Returns whether it was saved.
    @discardableResult
    func save(_ rule: Plug.Rule, of id: String) async -> Bool {
        let body: [String: JSON] = [
            "weekdays": .array(rule.weekdays.sorted().map(JSON.int)), "on_minute": JSON(rule.onMinute), "off_minute": JSON(rule.offMinute), "is_enabled": .bool(rule.isEnabled),
        ]
        do {
            let saved: Plug.Rule = try await rule.id == 0 ? api.send("POST", "plugs/\(id)/rules", body) : api.send("PUT", "plug-rules/\(rule.id)", body)
            edit(id) { plug in
                if let index = plug.rules.firstIndex(where: { $0.id == saved.id }) { plug.rules[index] = saved } else { plug.rules.append(saved) }
            }
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func delete(_ rule: Plug.Rule, of id: String) async -> Bool {
        do {
            try await api.perform("DELETE", "plug-rules/\(rule.id)")
            edit(id) { $0.rules.removeAll { $0.id == rule.id } }
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    private func edit(_ id: String, _ change: (inout Plug) -> Void) {
        guard let index = plugs.firstIndex(where: { $0.id == id }) else { return }
        changes += 1
        change(&plugs[index])
    }

    private func replace(_ plug: Plug) {
        if let index = plugs.firstIndex(where: { $0.id == plug.id }) { plugs[index] = plug }
    }

    // MARK: - Smart Life

    nonisolated struct Link: Decodable, Sendable { let token: String; let qr: String; let expiresAt: Date }
    private nonisolated struct Claim: Decodable, Sendable { let isLinked: Bool }

    func startLink(userCode: String) async throws -> Link {
        try await api.send("POST", "plugs/link", ["user_code": .string(userCode)])
    }

    func claim(_ link: Link) async throws -> Bool {
        let claim: Claim = try await api.send("POST", "plugs/link/\(link.token)/claim")
        if claim.isLinked { await refresh() }
        return claim.isLinked
    }

    func unlink() async {
        do {
            changes += 1
            keep(try await api.send("DELETE", "plugs/link"))
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The code that lets the app into the Smart Life account, until it is scanned.
@Observable
final class PlugLink {
    enum Phase { case asking, opening, showing(CGImage), expired }

    private(set) var phase = Phase.asking
    var userCode = ""
    var problem: String?
    @ObservationIgnored private var work: Task<Void, Never>?

    var canStart: Bool { !userCode.trimmed.isEmpty }

    func start(_ store: PlugStore) {
        guard canStart else { return }
        work?.cancel()
        problem = nil
        phase = .opening
        work = Task {
            do {
                let link = try await store.startLink(userCode: userCode.trimmed)
                guard let image = QRCode.image(for: link.qr) else { throw APIError.unreadable }
                phase = .showing(image)
                while Date.now < link.expiresAt {
                    try await Task.sleep(for: .seconds(3))
                    do {
                        if try await store.claim(link) { return }
                    } catch APIError.offline {
                        // It keeps asking when the connection comes back.
                    } catch APIError.rejected(status: 503, message: _) {}
                }
                phase = .expired
            } catch is CancellationError {
            } catch APIError.rejected(status: 404, message: _) {
                phase = .expired
            } catch {
                problem = error.localizedDescription
                phase = .asking
            }
        }
    }

    func cancel() {
        work?.cancel()
        phase = .asking
    }
}

nonisolated enum QRCode {
    /// Large enough to stay sharp when it is saved as a picture.
    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "Q"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 16, y: 16)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

nonisolated enum PlugLabel {
    static let icons = [
        "powerplug.fill", "lightbulb.fill", "lamp.floor.fill", "lamp.desk.fill", "fan.fill", "tv.fill", "desktopcomputer", "hifispeaker.fill",
        "cup.and.saucer.fill", "humidifier.fill", "washer.fill", "heater.vertical.fill", "tree.fill", "sparkles", "bolt.fill", "wifi.router.fill",
    ]

    /// The chosen icon, or one that goes with the name.
    static func icon(_ plug: Plug) -> String {
        if let icon = plug.icon, icons.contains(icon) { return icon }
        let name = plug.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Format.locale)
        let known: [(String, [String])] = [
            ("lightbulb.fill", ["lampara", "luz", "luces", "foco", "focos", "light", "lamp"]), ("fan.fill", ["ventilador", "abanico", "fan"]), ("tv.fill", ["television", "tele", "tv", "pantalla"]),
            ("cup.and.saucer.fill", ["cafe", "cafet"]), ("tree.fill", ["navidad", "arbol"]), ("humidifier.fill", ["humidificador", "difusor"]), ("washer.fill", ["lavadora", "secadora"]),
            ("heater.vertical.fill", ["calentador", "calefactor", "boiler"]), ("desktopcomputer", ["compu", "monitor", "escritorio"]), ("wifi.router.fill", ["modem", "router", "wifi"]),
        ]
        let words = name.split { !$0.isLetter }
        return known.first { _, starts in words.contains { word in starts.contains { word == $0 || ($0.count > 4 && word.hasPrefix($0)) } } }?.0 ?? icons[0]
    }

    static func status(_ plug: Plug) -> String {
        guard plug.online else { return "Sin conexión" }
        guard plug.isOn else { return "Apagado" }
        return plug.watts.map { "Prendido · \($0.formatted(.number.locale(Format.locale).precision(.fractionLength(0)))) W" } ?? "Prendido"
    }

    static func next(_ plug: Plug, at now: Date) -> String? {
        plug.online ? plug.next(after: now).map { "Se \($0.on ? "prende" : "apaga") \(when($0.at, now: now))" } : nil
    }

    static func when(_ date: Date, now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "en \(max(1, minutes)) min" }
        return BlockText.when(date, now: now)
    }

    static func hours(_ rule: Plug.Rule) -> String {
        switch (rule.onMinute, rule.offMinute) {
        case let (on?, off?): "\(BlockText.time(on)) a \(BlockText.time(off))"
        case let (on?, nil): "Prende \(BlockText.time(on))"
        case let (nil, off?): "Apaga \(BlockText.time(off))"
        case (nil, nil): "Sin hora"
        }
    }

    static func days(_ weekdays: Set<Int>) -> String {
        switch weekdays {
        case Set(0 ..< 7): "Todos los días"
        case Set(0 ..< 5): "Lunes a viernes"
        case [5, 6]: "Fines de semana"
        default: weekdays.sorted().map { BlockText.days[$0] }.joined(separator: ", ")
        }
    }
}

/// What a schedule does, chosen before its hours.
enum PlugRuleKind: String, CaseIterable, Identifiable {
    case range = "Rango", on = "Prender", off = "Apagar"
    var id: Self { self }

    init(_ rule: Plug.Rule) { self = rule.offMinute == nil ? .on : rule.onMinute == nil ? .off : .range }

    func applied(to rule: Plug.Rule) -> Plug.Rule {
        var rule = rule
        rule.onMinute = self == .off ? nil : rule.onMinute ?? 19 * 60
        rule.offMinute = self == .on ? nil : rule.offMinute ?? 23 * 60
        return rule
    }
}

/// The days, what it does and its hours, for the editor of each device.
struct PlugRuleFields: View {
    @Binding var rule: Plug.Rule

    var body: some View {
        Picker("Qué hace", selection: Binding { PlugRuleKind(rule) } set: { rule = $0.applied(to: rule) }) {
            ForEach(PlugRuleKind.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        WeekdayPicker(weekdays: rule.weekdays, tint: .orange) { rule.weekdays = $0 }
        if rule.onMinute != nil { DatePicker("Se prende", selection: time($rule.onMinute), displayedComponents: .hourAndMinute) }
        if rule.offMinute != nil { DatePicker("Se apaga", selection: time($rule.offMinute), displayedComponents: .hourAndMinute) }
        if let on = rule.onMinute, let off = rule.offMinute {
            if on == off {
                Label("Las dos horas son iguales.", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
            } else if off < on {
                Text("Se apaga al día siguiente.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    static func isValid(_ rule: Plug.Rule) -> Bool { !rule.weekdays.isEmpty && rule.onMinute != rule.offMinute }

    private func time(_ minute: Binding<Int?>) -> Binding<Date> {
        Binding {
            let value = minute.wrappedValue ?? 0
            return Calendar.current.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minute.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
