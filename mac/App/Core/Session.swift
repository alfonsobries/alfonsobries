import Foundation

/// Whose Mac this is, and the stores of what they can control. The phone lets
/// it in; only the API rejecting the token ends it.
@Observable
final class Session {
    static let shared = Session()

    struct Home {
        let climate: ClimateStore
        let plugs: PlugStore
        let vpn: VPNStore
        let translator: TranslatorStore
        let gym: GymStore
        let plants: PlantStore
    }

    private(set) var person: Person?
    private(set) var api: API?
    private(set) var home: Home?
    let link = DeviceLink()

    private static let tokenKey = "mac-api-token"
    private static let personKey = "person"

    func restore() {
        guard api == nil, let token = Vault.get(Self.tokenKey), let data = UserDefaults.standard.data(forKey: Self.personKey),
              let person = try? JSONDecoder().decode(Person.self, from: data)
        else { return }
        connect(token: token, person: person)
    }

    func signIn(token: String, person: Person) {
        Vault.set(token, for: Self.tokenKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(person), forKey: Self.personKey)
        connect(token: token, person: person)
    }

    func signOut() {
        if let api { Task { try? await api.perform("POST", "auth/logout") } }
        end()
    }

    private func end() {
        Vault.set(nil, for: Self.tokenKey)
        UserDefaults.standard.removeObject(forKey: Self.personKey)
        DiskCache.clearAll()
        Machine.shared.unpair()
        api = nil
        home = nil
        person = nil
    }

    private func connect(token: String, person: Person) {
        let api = API(token: token) { Task { @MainActor in Session.shared.end() } }
        self.api = api
        self.person = person
        let cache = "\(person.id)"
        home = Home(
            climate: ClimateStore(api: api, cache: DiskCache(name: cache)), plugs: PlugStore(api: api, cache: DiskCache(name: cache)), vpn: VPNStore(), translator: TranslatorStore(api: api, cacheName: cache),
            gym: GymStore(name: "gimnasio", standard: .gym, api: api, cache: DiskCache(name: cache)),
            plants: PlantStore(name: "plantas", standard: Plants(), api: api, cache: DiskCache(name: cache))
        )
    }
}

/// The code this Mac shows until the phone approves it.
@Observable
final class DeviceLink {
    enum Phase: Equatable { case idle, opening, showing(code: String), expired, failed(String) }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private var work: Task<Void, Never>?

    nonisolated struct Opened: Decodable, Sendable { let code: String; let secret: String; let expiresAt: Date }
    /// Without a token while nobody has approved it.
    nonisolated struct Answer: Decodable, Sendable { let token: String?; let user: Person? }

    static func address(_ code: String) -> String { "alfonsobries://entrar/\(code)" }

    func start() {
        work?.cancel()
        phase = .opening
        work = Task {
            let api = API(token: "")
            do {
                let link: Opened = try await api.send("POST", "auth/devices", ["name": .string(Host.current().localizedName ?? "Mac")])
                phase = .showing(code: link.code)
                while Date.now < link.expiresAt {
                    try await Task.sleep(for: .seconds(3))
                    // A lost connection only means asking again.
                    guard let data = try await claim(link, api) else { continue }
                    let answer = try API.decode(Answer.self, from: data)
                    if let token = answer.token, let person = answer.user {
                        phase = .idle
                        Session.shared.signIn(token: token, person: person)
                        return
                    }
                }
                phase = .expired
            } catch is CancellationError {
            } catch APIError.rejected(status: 404, message: _) {
                phase = .expired
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        work?.cancel()
        phase = .idle
    }

    private func claim(_ link: Opened, _ api: API) async throws -> Data? {
        do {
            return try await api.data("POST", "auth/devices/\(link.code)/claim", body: ["secret": .string(link.secret)])
        } catch APIError.offline {
            return nil
        }
    }
}
