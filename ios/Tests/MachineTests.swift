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
    @Test func aVoiceNoteComesBackAsOne() throws {
        let said = MachineFiles.question(said: "Revisa el build.\n\nY avísame.", in: "/Users/a/iPhone/Notas de voz/Nota 1.m4a", seconds: 12.4)
        let question = MachineFiles.question(said, sent: ["/Users/a/iPhone/plano.pdf"])
        let (rest, files) = MachineFiles.read(question: question)
        let (text, note) = MachineFiles.readNote(rest)
        #expect(text == "Revisa el build.\n\nY avísame.")
        #expect(note == .init(path: "/Users/a/iPhone/Notas de voz/Nota 1.m4a", duration: 12, transcript: text))
        #expect(files.map(\.path) == ["/Users/a/iPhone/plano.pdf"])
        #expect(MachineFiles.readNote("Lo dije en una nota de voz").note == nil)
    }

    @Test func aVoiceNoteKeepsItsRecordingWhileItIsSent() throws {
        var transcript = MachineTranscript()
        let local = URL(filePath: "/tmp/nota.m4a")
        _ = transcript.ask("", pictures: [], audio: .init(url: local, duration: 3.2))
        transcript.heard("Hola")
        #expect(transcript.messages[0].audio?.transcript == "Hola")
        transcript.sent(MachineFiles.question(said: "Hola", in: "/Users/a/nota.m4a", seconds: 3.2))
        #expect(transcript.messages[0].audio == .init(url: local, path: "/Users/a/nota.m4a", duration: 3, transcript: "Hola"))
        #expect(transcript.messages[0].text.isEmpty)
    }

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

    private func entry(_ id: Int, _ type: String, _ text: String = "") throws -> JSON {
        let rest = switch type {
        case "assistant": #","content":[{"type":"text","text":"\#(text)"}]"#
        case "compaction": #","status":"completed","reason":"auto","summary":"\#(text)""#
        default: #","text":"\#(text)""#
        }
        return try JSONDecoder().decode(JSON.self, from: Data(#"{"id":"m\#(id)","type":"\#(type)"\#(rest)}"#.utf8))
    }

    private func event(_ type: String, _ data: String) throws -> MachineEvent {
        try #require(MachineEvent(line: #"data: {"type":"\#(type)","data":\#(data)}"#))
    }

    @Test func olderPagesGoAboveAndJoinTheAnswerTheyCut() throws {
        var transcript = MachineTranscript()
        let newest = [try entry(4, "assistant", "dos"), try entry(5, "idle"), try entry(6, "user", "¿Y luego?"), try entry(7, "assistant", "tres"), try entry(8, "idle")]
        let reached = transcript.load(newest: newest)
        #expect(!reached)
        let ids = transcript.messages.map(\.id)

        transcript.load(older: [try entry(3, "assistant", "uno")])
        #expect(transcript.messages.map(\.id) == ids)
        #expect(transcript.messages[0].parts == [.text("uno"), .text("dos")])

        transcript.load(older: [try entry(1, "user", "Cuenta"), try entry(2, "system")])
        #expect(transcript.messages.map(\.text) == ["Cuenta", "uno\n\ndos", "¿Y luego?", "tres"])
        #expect(Array(transcript.messages.map(\.id).dropFirst()) == ids)
    }

    @Test func olderPagesLeaveTheAnswerThatIsArriving() throws {
        var transcript = MachineTranscript()
        transcript.load(newest: [try entry(3, "user", "Hola"), try entry(4, "assistant", "Qué tal"), try entry(5, "idle")])
        _ = transcript.ask("Sigue", pictures: [])
        transcript.apply(try event("session.text.delta", #"{"assistantMessageID":"m7","ordinal":0,"delta":"Voy"}"#))
        transcript.load(older: [try entry(1, "user", "Antes"), try entry(2, "assistant", "Sí")])
        transcript.apply(try event("session.text.delta", #"{"assistantMessageID":"m7","ordinal":0,"delta":" ya"}"#))
        #expect(transcript.messages.map(\.text) == ["Antes", "Sí", "Hola", "Qué tal", "Sigue", "Voy ya"])
        #expect(transcript.isRunning)
    }

    @Test func aRefreshKeepsTheOlderPagesUnlessThereIsAGap() throws {
        var transcript = MachineTranscript()
        transcript.load(newest: [try entry(3, "user", "Tres"), try entry(4, "idle")])
        transcript.load(older: [try entry(1, "user", "Uno"), try entry(2, "idle")])
        let joined = transcript.load(newest: [try entry(4, "idle"), try entry(5, "user", "Cinco"), try entry(6, "idle")])
        #expect(joined)
        #expect(transcript.messages.map(\.text) == ["Uno", "Tres", "Cinco"])
        let apart = transcript.load(newest: [try entry(90, "user", "Noventa"), try entry(91, "idle")])
        #expect(!apart)
        #expect(transcript.messages.map(\.text) == ["Noventa"])
    }

    @Test func aSummaryInTheMiddleOfAnAnswerKeepsBothHalves() throws {
        var transcript = MachineTranscript()
        _ = transcript.ask("Revisa todo", pictures: [])
        transcript.apply(try event("session.compaction.started", #"{"reason":"auto"}"#))
        #expect(transcript.messages.map(\.role) == [.user, .summary, .assistant] && transcript.isSummarizing)
        transcript.apply(try event("session.compaction.failed", #"{"reason":"auto"}"#))
        #expect(transcript.messages.map(\.role) == [.user, .assistant])

        transcript.apply(try event("session.text.ended", #"{"assistantMessageID":"a","ordinal":0,"text":"Primero"}"#))
        transcript.apply(try event("session.compaction.started", #"{"reason":"auto"}"#))
        transcript.apply(try event("session.compaction.ended", #"{"reason":"auto","text":"Se pidió revisar"}"#))
        transcript.apply(try event("session.text.ended", #"{"assistantMessageID":"b","ordinal":0,"text":"Después"}"#))
        transcript.apply(try event("session.execution.succeeded", "{}"))
        #expect(transcript.messages.map(\.text) == ["Revisa todo", "Primero", "Se pidió revisar", "Después"])
        #expect(transcript.messages.allSatisfy { !$0.isWorking })

        var reopened = MachineTranscript()
        reopened.load(newest: [try entry(1, "user", "Revisa todo"), try entry(2, "assistant", "Primero"), try entry(3, "compaction", "Se pidió revisar"), try entry(4, "assistant", "Después"), try entry(5, "idle")])
        #expect(reopened.messages.map(\.role) == [.user, .assistant, .summary, .assistant] && !reopened.isRunning)
    }

    @Test(arguments: [
        ("http://mac.red.ts.net:8712", true), ("https://mac.red.ts.net", true), ("https://example.com", false),
        ("http://example.com/.ts.net", false), ("http://fakets.net", false), ("ftp://mac.red.ts.net", false),
    ])
    func onlyPairsInsideThePrivateNetwork(address: String, isAccepted: Bool) throws {
        #expect(try Machine.Pairing.isTrusted(#require(URL(string: address))) == isAccepted)
    }
}

struct MarkdownPiecesTests {
    private let answer = "# Plan\n\nPrimero esto.\n\n1. Uno\n\n2. Dos\n\n```swift\nlet a = 1\n\nlet b = 2\n```\n\nLuego esto otro.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nFin."

    @Test func cutsBetweenParagraphsOnly() {
        let pieces = MarkdownText.pieces(of: answer, atLeast: 10)
        #expect(pieces == [
            "# Plan\n\nPrimero esto.\n\n1. Uno\n\n2. Dos\n\n```swift\nlet a = 1\n\nlet b = 2\n```",
            "Luego esto otro.\n\n| a | b |\n|---|---|\n| 1 | 2 |", "Fin.",
        ])
        #expect(pieces.joined(separator: "\n\n") == answer)
    }

    @Test func whatIsAlreadyWrittenNeverChanges() {
        var before: [String] = []
        for end in 1 ... answer.count {
            let now = MarkdownText.pieces(of: String(answer.prefix(end)), atLeast: 10)
            #expect(Array(now.prefix(max(0, before.count - 1))) == Array(before.dropLast()))
            before = now
        }
    }
}

struct ChatStretchTests {
    private func answer(_ steps: Int) -> ChatMessage {
        var message = ChatMessage(id: UUID().uuidString, role: .assistant)
        message.parts = Array(repeating: .text("a"), count: steps)
        return message
    }

    @Test func countsStepsAndAlwaysMovesOn() {
        let messages = [answer(1), answer(90), answer(0), answer(3), answer(8)]
        #expect(messages.startOfStretch(before: 5, steps: 10) == 3)
        #expect(messages.startOfStretch(before: 3, steps: 10) == 1)
        #expect(messages.startOfStretch(before: 1, steps: 10) == 0)
        #expect([ChatMessage]().startOfStretch(before: 0) == 0)
    }
}

struct ChatCleaningTests {
    @Test func onlyChatsUnusedForAMonthCountAsOld() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 24 * 60 * 60
        let ages = ["a": now, "b": now.addingTimeInterval(-29 * day), "c": now.addingTimeInterval(-31 * day)]
        #expect(HistoryView.old(ages, now: now) == ["c"])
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
