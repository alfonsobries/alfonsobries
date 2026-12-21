import Foundation
import Testing
@testable import AlfonsoMac

struct AsksTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func ask(_ about: Asked, _ status: Asks.Status, until: TimeInterval? = nil, askedAgo: TimeInterval = 60) -> Asks.Ask {
        Asks.Ask(id: 1, about: about, minutes: 15, askedAt: now - askedAgo, status: status, until: until.map { now + $0 })
    }

    @Test func freesUntilItsTimeEnds() {
        let site = ask(.site("example.com"), .approved, until: 60)
        #expect(site.isFree(at: now))
        #expect(!site.isFree(at: now + 60))
        #expect(!ask(.site("example.com"), .denied).isFree(at: now))
        #expect(!ask(.site("example.com"), .pending).isFree(at: now))
    }

    @Test func waitsTwoHours() {
        #expect(ask(.app(id: "com.example.app", name: "Ejemplo"), .pending).isWaiting(at: now))
        #expect(!ask(.site("example.com"), .pending, askedAgo: 7200).isWaiting(at: now))
    }

    @Test func keepsWhatItAsked() throws {
        let defaults = try #require(UserDefaults(suiteName: "asks-test"))
        defer { defaults.removePersistentDomain(forName: "asks-test") }
        let asks = Asks(defaults: defaults)
        asks.keep([ask(.site("example.com"), .approved, until: 60), ask(.app(id: "com.example.app", name: "Ejemplo"), .approved, until: 60)], now: now)
        let again = Asks(defaults: defaults)
        #expect(again.freeSites(at: now) == ["example.com"])
        #expect(again.freeApps(at: now) == ["com.example.app"])
        #expect(again.freeSites(at: now + 61).isEmpty)
    }

    @Test func theVaultKeepsTheSession() {
        Vault.set("valor", for: "prueba-vault")
        #expect(Vault.get("prueba-vault") == "valor")
        Vault.set(nil, for: "prueba-vault")
        #expect(Vault.get("prueba-vault") == nil)
    }
}
