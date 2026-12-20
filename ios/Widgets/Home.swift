import Foundation
import WidgetKit

/// What the widgets ask: the VPN through Alfonso's Mac, the air conditioners
/// through the family API. Both read what the app keeps in the shared keychain.
enum Home {
    enum Failure: Error { case notSetUp, offline, rejected }

    struct VPN: Decodable, Sendable {
        var on: Bool
        var state: String
        var country: String?
        var reach: String
        var changing: String?
    }

    struct Unit: Decodable, Identifiable, Sendable {
        struct State: Decodable, Sendable { var power: Bool }
        var id: String
        var name: String
        var online: Bool
        var state: State?
        var isOn: Bool { state?.power ?? false }
    }

    static let vpnKind = "vpn"
    static let climateKind = "climate"

    // MARK: VPN

    private struct Pairing: Decodable { let url: URL; let password: String }

    static var hasMac: Bool { pairing != nil }

    private static var pairing: Pairing? {
        Vault.get("machine-pairing").flatMap { try? JSONDecoder().decode(Pairing.self, from: Data($0.utf8)) }
    }

    static func vpn() async throws -> VPN {
        try JSONDecoder().decode(VPN.self, from: await mac("GET", "companion/vpn/brief"))
    }

    /// Turning on keeps the last country and who goes through it.
    static func setVPN(_ on: Bool) async throws {
        _ = try await mac("POST", on ? "companion/vpn/on" : "companion/vpn/off")
    }

    private static func mac(_ method: String, _ path: String) async throws -> Data {
        guard let pairing else { throw Failure.notSetUp }
        var request = URLRequest(url: pairing.url.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("Basic \(Data("opencode:\(pairing.password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        return try await run(request, accepting: 200 ..< 300, also: [409])
    }

    // MARK: Air conditioners

    static func units() async throws -> [Unit] {
        struct Overview: Decodable { let units: [Unit] }
        struct Envelope: Decodable { let data: Overview }
        return try JSONDecoder().decode(Envelope.self, from: await api("GET", "climate")).data.units
    }

    static func setPower(_ on: Bool, units ids: [String]) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { _ = try await api("PATCH", "climate/units/\(id)", body: ["power": on]) }
            }
            try await group.waitForAll()
        }
    }

    private static func api(_ method: String, _ path: String, body: [String: Bool]? = nil) async throws -> Data {
        guard let token = Vault.get("api-token") else { throw Failure.notSetUp }
        var request = URLRequest(url: Config.apiURL.appending(path: path))
        request.httpMethod = method
        // The server reaches every unit through the maker's cloud; a cold call takes seconds.
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return try await run(request, accepting: 200 ..< 300)
    }

    private static func run(_ request: URLRequest, accepting ok: Range<Int>, also: Set<Int> = []) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard ok.contains(status) || also.contains(status) else { throw status == 401 ? Failure.notSetUp : Failure.rejected }
        return data
    }

    // MARK: Countries

    static func flag(_ code: String) -> String {
        code.unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map(String.init).joined()
    }

    static func countryName(_ code: String) -> String {
        Locale(identifier: "es").localizedString(forRegionCode: code) ?? code
    }
}
