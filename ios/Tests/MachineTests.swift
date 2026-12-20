@testable import Alfonso
import Foundation
import Testing

private final class Here {}

private func events() throws -> [MachineEvent] {
    let url = try #require(Bundle(for: Here.self).url(forResource: "conversation", withExtension: "sse", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").compactMap(MachineEvent.init)
}

@MainActor
@Suite struct MachineTranscriptTests {
    @Test func buildsOneAnswerOutOfAWholeRun() throws {
        var transcript = MachineTranscript()
        _ = transcript.ask("¿Qué hay aquí?", pictures: [])
        for event in try events() { transcript.apply(event) }

        #expect(transcript.messages.count == 2)
        let answer = try #require(transcript.messages.last)
        #expect(answer.status == .completed)
        #expect(!transcript.isRunning)
        #expect(transcript.permissions.isEmpty)
        #expect(!answer.text.isEmpty)

        let runs = answer.parts.compactMap { if case let .tool(run) = $0 { run } else { nil } }
        #expect(runs.map(\.input) == ["ls -la"])
        #expect(runs.map(\.state) == [.done])
    }

    @Test func asksForPermissionUntilItIsAnswered() throws {
        var transcript = MachineTranscript()
        _ = transcript.ask("¿Qué hay aquí?", pictures: [])
        let all = try events()
        let asked = try #require(all.firstIndex { $0.type == "permission.asked" })

        all[...asked].forEach { transcript.apply($0) }
        #expect(transcript.permissions.map(\.resources) == [["ls -la"]])

        transcript.apply(all[asked + 1])
        #expect(transcript.permissions.isEmpty)
    }

    @Test func showsWhatAnEditChanges() throws {
        let data = Data(#"{"id":"per_1","sessionID":"ses_1","action":"edit","resources":["calc.py"],"save":["*"],"metadata":{"files":[{"file":"calc.py","patch":"Index: calc.py\n===\n--- calc.py\n+++ calc.py\n@@ -1,2 +1,2 @@\n def suma(a, b):\n-    return a - b\n+    return a + b\n","status":"modified","additions":1,"deletions":1}]},"source":{"type":"tool"}}"#.utf8)
        let permission = try #require(MachinePermission(JSONDecoder().decode(JSON.self, from: data)))
        #expect(permission.changes == ["-    return a - b", "+    return a + b"])
    }

    @Test func stoppingClosesWhatWasRunning() throws {
        var transcript = MachineTranscript()
        _ = transcript.ask("Hola", pictures: [])
        let all = try events()
        all.prefix { $0.type != "session.tool.success" }.forEach { transcript.apply($0) }
        transcript.fail("Tu Mac no responde.")

        let answer = try #require(transcript.messages.last)
        #expect(answer.status == .failed)
        #expect(answer.error == "Tu Mac no responde.")
        let runs = answer.parts.compactMap { if case let .tool(run) = $0 { run } else { nil } }
        #expect(runs.allSatisfy { $0.state != .running })
    }

    @Test(arguments: [
        ("http://mac.red.ts.net:8712", true), ("https://mac.red.ts.net", true), ("https://example.com", false),
        ("http://example.com/.ts.net", false), ("http://fakets.net", false), ("ftp://mac.red.ts.net", false),
    ])
    func onlyPairsInsideThePrivateNetwork(address: String, isAccepted: Bool) throws {
        #expect(try Machine.Pairing.isTrusted(#require(URL(string: address))) == isAccepted)
    }
}

struct MachineFilesTests {
    @Test func linksBecomeFiles() {
        let answer = "Listo: [el reporte](/Users/a/Mi carpeta/reporte%20final.pdf) y ![](./foto.png). También [calc](calc.py:12)."
        let (text, files) = MachineFiles.read(answer: answer, directory: "/Users/a/proyecto")
        #expect(files.map(\.path) == ["/Users/a/Mi carpeta/reporte final.pdf", "/Users/a/proyecto/foto.png", "/Users/a/proyecto/calc.py"])
        #expect(text == "Listo: **el reporte** y **foto.png**. También **calc**.")
    }

    @Test func aLinkOnItsOwnLineIsOnlyACard() {
        let (text, files) = MachineFiles.read(answer: "Ahí van:\n\n- [a.pdf](/x/a.pdf)\n- [b.pdf](/x/b.pdf)\n\nSon dos.", directory: nil)
        #expect(text == "Ahí van:\n\nSon dos." && files.map(\.name) == ["a.pdf", "b.pdf"])
    }

    @Test(arguments: ["Mira [esto](https://example.com/a.pdf)", "Usa `lista[0](/a/b)`", "```swift\nlista[0](/a/b)\n```", "[arriba](#inicio)", "[correo](mailto:a@b.c)"])
    func leavesTheRestAlone(_ answer: String) {
        let (text, files) = MachineFiles.read(answer: answer, directory: "/Users/a")
        #expect(text == answer && files.isEmpty)
    }

    @Test func aQuestionReadsAsItWasWritten() {
        let paths = ["/Users/a/Downloads/iPhone/nota.pdf", "/Users/a/Downloads/iPhone/datos 2.csv"]
        for text in ["Resume esto", ""] {
            let (written, files) = MachineFiles.read(question: MachineFiles.question(text, sent: paths))
            #expect(written == text && files.map(\.path) == paths)
        }
        #expect(MachineFiles.question("Hola", sent: []) == "Hola")
    }
}

@Suite struct VPNTests {
    @Test func readsWhatTheMacReports() throws {
        let json = #"""
        {"on": true, "state": "connected", "country": "CA", "profile": "NordVPN CA", "everyone": false,
         "devices": [{"mac": "AA-BB-CC-00-00-01", "name": "Sala TV", "kind": "entertainment", "online": true, "vpn": true, "favorite": true}],
         "reach": "ok", "changing": null, "problem": null}
        """#
        let status = try JSONDecoder().decode(HomeVPN.self, from: Data(json.utf8))
        #expect(status.state == .connected && status.country == "CA" && !status.everyone)
        #expect(status.devices.first?.icon == "tv")
        let plug = try JSONDecoder().decode(HomeVPN.Device.self, from: Data(#"{"mac": "24-0A-C4-00-00-01", "name": "ESP_1", "kind": "pc", "online": true, "vpn": false, "favorite": false, "maker": "Espressif", "connection": "2.4 GHz", "router_name": "ESP_1"}"#.utf8))
        #expect(plug.makerHint == "Suele ser un enchufe, foco o aparato inteligente" && plug.connectionName == "Wi-Fi 2.4 GHz" && plug.routerName == "ESP_1")
    }

    @Test func namesCountriesInSpanishWithTheirFlag() {
        #expect(VPNCountry.name("CA") == "Canadá")
        #expect(VPNCountry.flag("CA") == "🇨🇦")
    }
}
