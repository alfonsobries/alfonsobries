@testable import Alfonso
import CoreLocation
import Foundation
import Testing

@MainActor
@Suite struct StreamTests {
    @Test(arguments: [
        ("Hola", " Saida", 4, "Hola Saida"),
        // A piece that arrives twice, or that the reply already had.
        ("Hola Saida", " Saida", 4, "Hola Saida"),
        ("Hola Sai", " Saida", 4, "Hola Saida"),
        // The server counts like JavaScript: an emoji is two.
        ("☕️🛒", " listo", 4, "☕️🛒 listo"),
        ("", "Hola", 0, "Hola"),
    ])
    func joinsPieces(text: String, delta: String, offset: Int, expected: String) {
        #expect(AssistantThread.join(text, delta, at: offset) == expected)
    }

    @Test func noticesAMissingPiece() {
        #expect(AssistantThread.join("Hola", "!", at: 9) == nil)
    }
}

@MainActor
@Suite struct PresenceTests {
    private let home = PresenceMonitor.Home(latitude: 19.4326, longitude: -99.1332, radius: 150)

    private func location(metersNorth meters: Double, accuracy: Double) -> CLLocation {
        CLLocation(coordinate: .init(latitude: 19.4326 + meters / 111_000, longitude: -99.1332), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 0, timestamp: .now)
    }

    @Test func tellsHomeFromAway() {
        #expect(PresenceMonitor.place(of: location(metersNorth: 20, accuracy: 10), home: home) == .home)
        #expect(PresenceMonitor.place(of: location(metersNorth: 900, accuracy: 30), home: home) == .away)
    }

    @Test func aVagueFixCountsAsHome() {
        #expect(PresenceMonitor.place(of: location(metersNorth: 900, accuracy: 1200), home: home) == .home)
    }
}

@MainActor
@Suite struct LinkTests {
    @Test func opensLabelsAndApps() throws {
        #expect(try Router.boxToken(in: #require(URL(string: "https://\(Config.labelsHost)/b/abc123"))) == "abc123")
        #expect(try Router.boxToken(in: #require(URL(string: "https://example.com/b/abc123"))) == nil)
        #expect(try Router.boxToken(in: #require(URL(string: "https://\(Config.labelsHost)/b"))) == nil)

        let router = Router()
        try router.open(#require(URL(string: "alfonsobries://aires")))
        #expect(router.app == .climate)
        #expect(router.tab == .apps)
    }

    @Test func aLinkNeverPairsAMachine() throws {
        let before = Machine.shared.pairing
        try Router().open(#require(URL(string: "alfonsobries://machine?url=http://x.ts.net&password=otra")))
        #expect(Machine.shared.pairing == before)
    }
}

@MainActor
@Suite struct TextTests {
    @Test func splitsATranslationFromItsAdvice() {
        let (text, advice) = Translation.split("```\nCan we move it?\n```\n\nSay **move**, not *change*.")
        #expect(text == "Can we move it?")
        #expect(advice == "Say **move**, not *change*.")
        #expect(Translation.split("Hello").text == "Hello")
        #expect(Translation.split("```text\nHello").text == "Hello")
    }

    @Test(arguments: [("85", 85.0), ("1,50", 1.5), ("$ 420.90", 420.9), ("0", nil), ("", nil), ("1.2.3", nil)])
    func readsAmounts(text: String, amount: Double?) {
        #expect(ExpenseEditor.parse(text) == amount)
    }

    @Test func keepsTemperaturesWithinTheUnit() {
        let limits = ClimateUnit.Capabilities(modes: [], fanSpeeds: [], swings: [], minTemperature: 16, maxTemperature: 30, halfDegrees: true, eco: false, turbo: false)
        #expect(limits.clamp(23.7) == 23.5)
        #expect(limits.clamp(40) == 30)
        #expect(limits.clamp(3) == 16)
    }

    @Test func packsLabelsOnThePage() throws {
        #expect(LabelSheet.grid(.large) == (2, 2))
        #expect(LabelSheet.grid(.small).columns == 3)
        let url = try #require(URL(string: "https://example.com/b/abc"))
        let code = try #require(LabelSheet.modules(url))
        #expect(code.allSatisfy { $0.count == code.count })
        // Its corner is the finder pattern: seven dark squares in a row.
        #expect(code[0].prefix(8) == [true, true, true, true, true, true, true, false])
    }
}
