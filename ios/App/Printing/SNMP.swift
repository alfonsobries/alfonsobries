import Foundation
import Network

/// Asks a printer for one of its values. Only what it takes to read one.
nonisolated enum SNMP {
    static func get(_ name: String, from host: String) async throws -> Data {
        // The question can get lost on the way.
        for attempt in 1 ... 3 {
            let wire = Wire(host: host, port: 161, using: .udp)
            defer { wire.close() }
            do {
                try await wire.open(within: 2)
                try await wire.send(question(name))
                if let value = answer(try await wire.readMessage(within: 2)) { return value }
                throw Wire.Failure.closed
            } catch {
                try Task.checkCancellation()
                if attempt == 3 { throw error }
            }
        }
        throw Wire.Failure.closed
    }

    static func question(_ name: String) -> Data {
        let parts = name.split(separator: ".").compactMap { Int($0) }
        let id = Data([UInt8(parts[0] * 40 + parts[1])]) + parts.dropFirst(2).reduce(into: Data()) { $0 += base128($1) }
        let pair = field(0x30, field(0x06, id) + field(0x05, Data()))
        let body = field(0x02, Data([1])) + field(0x02, Data([0])) + field(0x02, Data([0])) + field(0x30, pair)
        return field(0x30, field(0x02, Data([0])) + field(0x04, Data("public".utf8)) + field(0xA0, body))
    }

    /// The value, or nothing when the printer doesn't have it.
    static func answer(_ data: Data) -> Data? {
        guard let message = fields(data).first, let body = fields(message.value).last, body.tag == 0xA2 else { return nil }
        let parts = fields(body.value)
        guard parts.count == 4, parts[1].value.allSatisfy({ $0 == 0 }), let pair = fields(parts[3].value).first else { return nil }
        let values = fields(pair.value)
        return values.count == 2 ? values[1].value : nil
    }

    private static func base128(_ value: Int) -> Data {
        var bytes = [UInt8(value & 0x7F)], rest = value >> 7
        while rest > 0 { bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
        return Data(bytes)
    }

    private static func field(_ tag: UInt8, _ value: Data) -> Data {
        let count = value.count
        let length: [UInt8] = count < 128 ? [UInt8(count)] : count < 256 ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 0xFF)]
        return Data([tag] + length) + value
    }

    private static func fields(_ data: Data) -> [(tag: UInt8, value: Data)] {
        let bytes = [UInt8](data)
        var found: [(tag: UInt8, value: Data)] = [], index = 0
        while index + 2 <= bytes.count {
            let tag = bytes[index]
            var length = Int(bytes[index + 1])
            index += 2
            if length > 127 {
                let size = length - 128
                guard size <= 4, index + size <= bytes.count else { return found }
                length = bytes[index ..< index + size].reduce(0) { $0 << 8 | Int($1) }
                index += size
            }
            guard index + length <= bytes.count else { return found }
            found.append((tag, Data(bytes[index ..< index + length])))
            index += length
        }
        return found
    }
}
