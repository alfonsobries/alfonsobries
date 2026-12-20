import Foundation
import WidgetKit

/// The house's VPN as the Mac reads it from the router. The router uses one
/// country at a time, for the whole house or for the devices on its list.
nonisolated struct HomeVPN: Decodable, Equatable, Sendable {
    enum State: String, Decodable, Sendable { case off, connecting, connected, unknown }
    /// Whether the Mac can talk to the router.
    enum Reach: String, Decodable, Sendable { case ok, setup, password, unreachable, unknown }

    struct Device: Decodable, Identifiable, Equatable, Sendable {
        let mac: String
        var name: String
        let kind: String
        let online: Bool
        var vpn: Bool
        var favorite: Bool
        /// What the router calls it; `name` is the one given in the app, when there is one.
        var routerName: String?
        var ip: String?
        /// "cable", "2.4 GHz", "5 GHz", "6 GHz" or "wifi".
        var connection: String?
        /// 1 to 3, on Wi-Fi.
        var signal: Int?
        /// The Deco it is connected to.
        var place: String?
        var maker: String?
        /// A made-up address, as phones and laptops use, that says nothing of the maker.
        var `private`: Bool?
        var id: String { mac }

        enum CodingKeys: String, CodingKey {
            case mac, name, kind, online, vpn, favorite, ip, connection, signal, place, maker, `private`
            case routerName = "router_name"
        }

        var kindName: String {
            switch kind {
            case "phone": "Teléfono"
            case "pc": "Computadora"
            case "tablet": "Tableta"
            case "entertainment": "Tele o consola"
            case "iot_device": "Aparato inteligente"
            default: "Otro"
            }
        }

        /// What a maker's devices usually are, for the makers whose name doesn't say it.
        var makerHint: String? {
            guard let maker = maker?.lowercased() else { return nil }
            let hints: [(String, String)] = [
                ("espressif", "Suele ser un enchufe, foco o aparato inteligente"),
                ("midea", "Suele ser un aire acondicionado"),
                ("amazon", "Suele ser un Echo, Fire TV o Kindle"),
                ("sony interactive", "Suele ser un PlayStation"),
                ("nintendo", "Suele ser un Nintendo Switch"),
                ("roku", "Suele ser un Roku"),
                ("tuya", "Suele ser un aparato inteligente"),
                ("google", "Suele ser un Chromecast o Nest"),
                ("sonos", "Suele ser una bocina Sonos"),
                ("ring", "Suele ser un timbre o cámara Ring"),
            ]
            return hints.first { maker.contains($0.0) }?.1
        }

        var connectionName: String? {
            switch connection {
            case nil: nil
            case "cable": "Cable"
            case "wifi": "Wi-Fi"
            case let band?: "Wi-Fi \(band)"
            }
        }

        var icon: String {
            switch kind {
            case "phone": "iphone"
            case "pc": "laptopcomputer"
            case "tablet": "ipad"
            case "entertainment": "tv"
            case "iot_device": "homekit"
            default: "dot.radiowaves.left.and.right"
            }
        }
    }

    var on: Bool
    var state: State
    var country: String?
    let profile: String?
    var everyone: Bool
    var devices: [Device]
    let reach: Reach
    var changing: String?
    let problem: String?
}

nonisolated struct VPNCountry: Decodable, Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    var id: String { code }

    var localizedName: String { Self.name(code) ?? name }
    var flag: String { Self.flag(code) }

    static func name(_ code: String) -> String? { Locale(identifier: "es").localizedString(forRegionCode: code) }
    static func flag(_ code: String) -> String {
        String(String.UnicodeScalarView(code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }))
    }
}

@Observable
final class VPNStore {
    private(set) var status: HomeVPN?
    private(set) var countries: [VPNCountry] = []
    private(set) var isUnreachable = false
    var problem: String?

    @ObservationIgnored private let machine = Machine.shared
    @ObservationIgnored private var wasChanging = false

    var isChanging: Bool { status?.changing != nil }

    /// `brief` leaves the devices out: the router takes seconds to list them.
    func refresh(brief: Bool = false) async {
        if !machine.isPaired { await machine.pair() }
        guard machine.isPaired else {
            isUnreachable = true
            return
        }
        do {
            if brief {
                nonisolated struct Brief: Decodable, Sendable {
                    let on: Bool, state: HomeVPN.State, country: String?, profile: String?, everyone: Bool
                    let reach: HomeVPN.Reach, changing: String?, problem: String?
                }
                let fresh = try JSONDecoder().decode(Brief.self, from: await request("GET", "companion/vpn/brief", timeout: 30))
                apply(HomeVPN(on: fresh.on, state: fresh.state, country: fresh.country, profile: fresh.profile, everyone: fresh.everyone,
                              devices: status?.devices ?? [], reach: fresh.reach, changing: fresh.changing, problem: fresh.problem))
            } else {
                apply(try JSONDecoder().decode(HomeVPN.self, from: await request("GET", "companion/vpn", timeout: 60)))
            }
            isUnreachable = false
        } catch is CancellationError {
        } catch {
            isUnreachable = true
        }
    }

    func loadCountries() async {
        guard countries.isEmpty else { return }
        nonisolated struct Listed: Decodable, Sendable { let countries: [VPNCountry] }
        if let listed = try? JSONDecoder().decode(Listed.self, from: await request("GET", "companion/vpn/countries", timeout: 40)) {
            countries = listed.countries.sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
        }
    }

    /// Turns it on in a country, or in the one it had.
    func turnOn(in country: String? = nil) async {
        await change("on", query: country.map { ["country": $0] } ?? [:]) {
            $0.on = true
            $0.state = .connecting
            if let country { $0.country = country }
        }
    }

    func turnOff() async {
        await change("off") {
            $0.on = false
            $0.state = .off
        }
    }

    func setEveryone(_ everyone: Bool) async {
        await change("everyone", query: ["on": everyone ? "1" : "0"]) { $0.everyone = everyone }
    }

    func set(_ device: HomeVPN.Device, inVPN: Bool) async {
        await change("device", query: ["mac": device.mac, "on": inVPN ? "1" : "0"]) { status in
            if let index = status.devices.firstIndex(where: { $0.mac == device.mac }) { status.devices[index].vpn = inVPN }
        }
    }

    func set(_ device: HomeVPN.Device, favorite: Bool) async {
        if let index = status?.devices.firstIndex(where: { $0.mac == device.mac }) { status?.devices[index].favorite = favorite }
        do {
            apply(try JSONDecoder().decode(HomeVPN.self, from: await request("POST", "companion/vpn/favorite", query: ["mac": device.mac, "on": favorite ? "1" : "0"])))
        } catch {
            await refresh()
        }
    }

    /// An empty name goes back to the router's.
    func rename(_ device: HomeVPN.Device, to name: String) async {
        let trimmed = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let index = status?.devices.firstIndex(where: { $0.mac == device.mac }) {
            status?.devices[index].name = trimmed.isEmpty ? (device.routerName ?? device.name) : trimmed
        }
        do {
            apply(try JSONDecoder().decode(HomeVPN.self, from: await request("POST", "companion/vpn/name", query: ["mac": device.mac, "name": trimmed])))
        } catch {
            await refresh()
        }
    }

    /// Shows the change at once; the Mac makes it in the background and the
    /// status says when it is done.
    private func change(_ action: String, query: [String: String] = [:], guess: (inout HomeVPN) -> Void) async {
        guard var shown = status, shown.changing == nil else { return }
        let before = status
        guess(&shown)
        shown.changing = action
        status = shown
        wasChanging = true
        do {
            apply(try JSONDecoder().decode(HomeVPN.self, from: await request("POST", "companion/vpn/\(action)", query: query)))
        } catch APIError.rejected(status: 409, message: _) {
            status = before
            problem = "Todavía se está aplicando el cambio anterior. Espera unos segundos."
        } catch is CancellationError {
        } catch {
            status = before
            problem = "Tu Mac no respondió. Revisa que Tailscale esté prendido."
        }
    }

    private func apply(_ fresh: HomeVPN) {
        // A change still running reports what was there before it; what the
        // screen guessed stays until it ends.
        if fresh.changing != nil, let shown = status, shown.changing != nil {
            status?.changing = fresh.changing
            if fresh.state == .connected, shown.on { status?.state = .connected }
            return
        }
        if wasChanging, fresh.changing == nil {
            wasChanging = false
            problem = Self.explain(fresh.problem, country: fresh.country)
        }
        if status?.on != fresh.on || status?.state != fresh.state || status?.country != fresh.country {
            WidgetCenter.shared.reloadTimelines(ofKind: "vpn")
            ControlCenter.shared.reloadControls(ofKind: "vpn")
        }
        status = fresh
    }

    private static func explain(_ problem: String?, country: String?) -> String? {
        switch problem {
        case nil: nil
        case "no-connection": "No se pudo conectar\(country.flatMap(VPNCountry.name).map { " con \($0)" } ?? ""). Apagué la VPN para que la casa no se quede sin internet."
        default: "El router no hizo el cambio. Intenta de nuevo."
        }
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:], timeout: TimeInterval = 40) async throws -> Data {
        do {
            return try await machine.data(method, path, query: query, timeout: timeout)
        } catch APIError.unauthorized {
            await machine.pair()
            return try await machine.data(method, path, query: query, timeout: timeout)
        }
    }
}
