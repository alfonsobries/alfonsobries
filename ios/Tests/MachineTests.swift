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
        ("alfonsobries://machine?url=http://mac.red.ts.net:8712&password=secreta&name=Mac", true),
        ("alfonsobries://machine?url=https://mac.red.ts.net&password=secreta", true),
        ("alfonsobries://machine?url=https://example.com&password=secreta", false),
        ("alfonsobries://machine?url=http://example.com&password=secreta", false),
        ("alfonsobries://machine?url=http://fakets.net&password=secreta", false),
        ("alfonsobries://machine?url=http://mac.red.ts.net", false),
    ])
    func onlyPairsInsideThePrivateNetwork(link: String, isAccepted: Bool) throws {
        #expect(try (Machine.Pairing(#require(URL(string: link))) != nil) == isAccepted)
    }
}
