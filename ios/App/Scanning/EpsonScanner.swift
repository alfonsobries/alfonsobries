import Foundation

nonisolated enum ScanFailure: LocalizedError {
    case unreachable, busy, interrupted, refused, cancelled, unwritable

    var errorDescription: String? {
        switch self {
        case .unreachable: "El escáner no responde. Revisa que la Epson esté prendida y vuelve a intentar."
        case .busy: "La Epson está ocupada. Espera a que termine y vuelve a intentar."
        case .interrupted: "Se cortó la conexión con el escáner. Vuelve a intentar."
        case .refused: "El escáner no pudo leer la hoja. Apaga la Epson, préndela y vuelve a intentar."
        case .cancelled: "Se canceló desde la impresora."
        case .unwritable: "No se pudo preparar el archivo. Revisa que haya espacio en el iPhone y vuelve a intentar."
        }
    }
}

nonisolated struct ScanSettings: Equatable, Sendable {
    enum Detail: Int, CaseIterable, Identifiable {
        case quick = 150, normal = 300, fine = 600

        var id: Int { rawValue }
        var name: String { switch self { case .quick: "Ligera"; case .normal: "Normal"; case .fine: "Alta" } }
    }

    var detail = Detail.normal
    var isColor = true

    /// The whole glass, in dots.
    var width: Int { 850 * detail.rawValue / 100 / 8 * 8 }
    var height: Int { 1170 * detail.rawValue / 100 }

    var parameters: Data {
        func number(_ value: Int) -> String { String(format: "i%07d", value) }
        let dpi = number(detail.rawValue)
        return Data("#FB #COL\(isColor ? "C024" : "M008")#FMTJPG #JPGd090#GMMUG18#RSM\(dpi)#RSS\(dpi)#BSZi0262144#ACQ\(number(0))\(number(0))\(number(width))\(number(height))".utf8)
    }
}

/// The glass of an Epson, over the wifi (ESC/I-2). One thing at a time: it
/// stays locked to whoever is scanning.
nonisolated struct EpsonScanner: Sendable {
    let host: String
    var port = 1865

    /// What it answers: a name, how much comes next and some short facts.
    struct Reply: Equatable {
        let name: String
        let size: Int
        let facts: [String]

        init?(_ data: Data) {
            let text = String(decoding: data, as: UTF8.self)
            guard data.count >= 12, text.dropFirst(4).first == "x", let size = Int(text.dropFirst(5).prefix(7), radix: 16) else { return nil }
            name = String(text.prefix(4))
            self.size = size
            facts = text.dropFirst(12).split(separator: "#").map(String.init).filter { !$0.hasPrefix("---") }
        }

        func has(_ prefix: String) -> Bool { facts.contains { $0.hasPrefix(prefix) } }
    }

    /// The picture as it arrives, from the first row to the last.
    @concurrent func scan(_ settings: ScanSettings, arrived: @escaping @Sendable (Data) -> Void) async throws -> Data {
        let wire = Wire(host: host, port: port)
        defer { wire.close() }
        do { try await wire.open() } catch { throw ScanFailure.unreachable }
        let link = Link(wire: wire)
        do {
            try await link.lock()
            let result: Result<Data, any Error>
            do { result = .success(try await read(settings, link, arrived)) } catch { result = .failure(error) }
            // Left locked, nobody else could scan for five minutes.
            if case .failure = result { _ = try? await link.ask("CAN ") }
            _ = try? await link.ask("FIN ")
            try? await link.unlock()
            return try result.get()
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as ScanFailure {
            throw failure
        } catch {
            throw ScanFailure.interrupted
        }
    }

    private func read(_ settings: ScanSettings, _ link: Link, _ arrived: @Sendable (Data) -> Void) async throws -> Data {
        try await link.begin()
        guard try await link.ask("PARA", settings.parameters).0.has("parOK") else { throw ScanFailure.refused }
        _ = try await link.ask("TRDT")

        var picture = Data()
        while true {
            try Task.checkCancellation()
            let (reply, piece) = try await link.ask("IMG ")
            if reply.has("err") { throw ScanFailure.refused }
            if reply.has("atnCAN") { throw ScanFailure.cancelled }
            if !piece.isEmpty { picture += piece; arrived(picture) }
            if reply.has("pen") { break }
            if piece.isEmpty { try await Task.sleep(for: .milliseconds(80)) }
        }
        // It fills the last piece with leftovers.
        guard let end = picture.range(of: Data([0xFF, 0xD9]), options: .backwards) else { throw ScanFailure.interrupted }
        return picture[..<end.upperBound]
    }

    private struct Link {
        let wire: Wire

        func lock() async throws {
            // While somebody else scans, it hangs up instead of answering.
            do {
                _ = try await packet()
                try await send(0x2100, Data([1, 0xA0, 4, 0, 0, 1, 0x2C]))
                guard try await packet().first == 6 else { throw ScanFailure.busy }
            } catch {
                try Task.checkCancellation()
                throw ScanFailure.busy
            }
        }

        func unlock() async throws { try await send(0x2101) }

        func begin() async throws {
            guard try await pass(Data([0x1C, 0x58]), reply: 1).first == 6 else { throw ScanFailure.busy }
        }

        func ask(_ name: String, _ values: Data = Data()) async throws -> (Reply, Data) {
            let header = Data((name + "x" + String(format: "%07X", values.count)).utf8)
            var answer = try await pass(header, reply: values.isEmpty ? 64 : 0)
            if !values.isEmpty { answer = try await pass(values, reply: 64) }
            guard let reply = Reply(answer) else { throw ScanFailure.interrupted }
            if reply.has("nrdBUSY") { throw ScanFailure.busy }
            guard reply.name == name else { throw ScanFailure.refused }
            return (reply, reply.size > 0 ? try await pass(Data(), reply: reply.size) : Data())
        }

        private func pass(_ data: Data, reply: Int) async throws -> Data {
            try await send(0x2000, Self.bytes(data.count) + Self.bytes(reply) + data)
            return try await packet()
        }

        private func send(_ kind: UInt16, _ data: Data = Data()) async throws {
            var packet = Data("IS".utf8)
            packet += [UInt8(kind >> 8), UInt8(kind & 0xFF), 0, 12] as [UInt8]
            packet += Self.bytes(data.count)
            packet += [0, 0] as [UInt8]
            try await wire.send(packet + data)
        }

        private func packet() async throws -> Data {
            let header = [UInt8](try await wire.read(12))
            let size = header[6 ..< 10].reduce(0) { $0 << 8 | Int($1) }
            guard header[0] == 0x49, header[1] == 0x53, size < 16_000_000 else { throw ScanFailure.interrupted }
            return try await wire.read(size)
        }

        private static func bytes(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    }
}
