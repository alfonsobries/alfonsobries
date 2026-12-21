import SwiftUI
import Testing
@testable import Alfonso

private final class PlugServer: URLProtocol {
    nonisolated(unsafe) static var answer: (URLRequest, [String: Any]) -> (Int, String) = { _, _ in (500, "{}") }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&bytes, maxLength: bytes.count), count > 0 { body.append(contentsOf: bytes[..<count]) }
        }
        let (status, text) = Self.answer(request, (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct PlugTests {
    private static func json(on: Bool) -> String {
        #"{"id":"tuya.a.switch_1","name":"Lámpara sala","online":true,"is_on":\#(on),"watts":12.3,"icon":null,"off_when_away":false,"timer":{"on":false,"at":"2026-12-22T00:30:00+00:00"},"rules":[{"id":1,"weekdays":[0],"on_minute":1080,"off_minute":60,"is_enabled":true}]}"#
    }

    private func store() -> PlugStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlugServer.self]
        return PlugStore(api: API(token: "", session: URLSession(configuration: configuration)), cache: DiskCache(name: "test-\(UUID().uuidString)"))
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func sendsOnlyTheLastTap() async throws {
        nonisolated(unsafe) var sent: [Bool] = []
        PlugServer.answer = { request, body in
            guard request.httpMethod == "PATCH", let on = body["is_on"] as? Bool else { return (200, #"{"data":{"is_linked":true,"plugs":[\#(Self.json(on: false))]}}"#) }
            sent.append(on)
            Thread.sleep(forTimeInterval: 0.1)
            return (200, #"{"data":\#(Self.json(on: on))}"#)
        }
        let store = store()
        await store.refresh()
        let id = try #require(store.plugs.first?.id)
        store.turn(id, on: true)
        try await wait { !sent.isEmpty }
        store.turn(id, on: false)
        store.turn(id, on: true)
        store.turn(id, on: false)
        try await wait { sent.count == 2 }
        try await Task.sleep(for: .milliseconds(250))
        #expect(sent == [true, false])
        #expect(store.plug(id)?.isOn == false)
    }

    @Test func goesBackWhenThePlugRefuses() async throws {
        PlugServer.answer = { request, _ in
            request.httpMethod == "PATCH" ? (409, #"{"message":"Ese conector está desconectado."}"#) : (200, #"{"data":{"is_linked":true,"plugs":[\#(Self.json(on: false))]}}"#)
        }
        let store = store()
        await store.refresh()
        store.turn("tuya.a.switch_1", on: true)
        #expect(store.plugs[0].isOn)
        try await wait { store.problem != nil }
        #expect(!store.plugs[0].isOn)
        #expect(store.problem == "Ese conector está desconectado.")
    }

    @Test func saysWhatComesNext() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        // Mondays from 18:00 to 01:00; the 21st is one.
        let rule = Plug.Rule(id: 1, weekdays: [0], onMinute: 1080, offMinute: 60, isEnabled: true)
        #expect(rule.next(on: true, after: at(21, 12), calendar: calendar)?.at == at(21, 18))
        #expect(rule.next(on: false, after: at(21, 12), calendar: calendar)?.at == at(22, 1))
        #expect(rule.next(on: false, after: at(22, 0), calendar: calendar)?.at == at(22, 1))
        #expect(rule.next(on: true, after: at(22, 0), calendar: calendar)?.at == at(28, 18))
    }

    @Test(arguments: [(false, nil, Plug.Leaving.nobody), (true, nil, .everyone), (true, "alfonso", .alfonso), (true, "saida", .saida), (false, "alfonso", .nobody)] as [(Bool, String?, Plug.Leaving)])
    func knowsWhoseLeavingCounts(isOn: Bool, member: String?, leaving: Plug.Leaving) {
        #expect(Plug(id: "", name: "", online: true, isOn: true, offWhenAway: isOn, awayMember: member, rules: []).leaving == leaving)
    }

    @Test func everyIconExists() {
        for icon in PlugLabel.icons { #expect(UIImage(systemName: icon) != nil, "\(icon)") }
    }

    @Test(arguments: [("Lámpara sala", "lightbulb.fill"), ("Árbol de Navidad", "tree.fill"), ("Cafetera", "cup.and.saucer.fill"), ("Teléfono", "powerplug.fill"), ("Tele", "tv.fill"), ("Cosa", "powerplug.fill")])
    func picksAnIconFromTheName(name: String, icon: String) {
        #expect(PlugLabel.icon(Plug(id: "", name: name, online: true, isOn: true, offWhenAway: false, rules: [])) == icon)
    }
}
