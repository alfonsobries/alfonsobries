import Foundation

/// An Epson without AirPrint. Pages go straight to its port, and how it is
/// doing is asked apart.
nonisolated struct EpsonPrinter: Sendable {
    let host: String
    let port: Int

    private static let statusName = "1.3.6.1.4.1.1248.1.2.2.1.1.1.4.1"
    private static let sheetsName = "1.3.6.1.2.1.43.10.2.1.4.1.1"
    private static let resetName = "1.3.6.1.4.1.1248.1.2.2.44.1.1.2.1.114.106.14.0.0.0.0.0.0.0.69.83.67.80.82.76.105.98"

    func status() async throws -> PrinterStatus {
        guard let status = PrinterStatus(epson: try await SNMP.get(Self.statusName, from: host)) else { throw PrintFailure.unreachable }
        return status
    }

    /// How many sheets it has printed in its life.
    func sheets() async -> Int? {
        try? await SNMP.get(Self.sheetsName, from: host).reduce(0) { $0 << 8 | Int($1) }
    }

    func reset() async { _ = try? await SNMP.get(Self.resetName, from: host) }

    enum Part: Sendable { case data(Data), file(URL) }

    /// One connection for the whole job. It takes each part as it prints.
    @concurrent func send(_ parts: [Part], progress: @escaping @Sendable (Double) -> Void) async throws {
        let total = try parts.reduce(0) { sum, part in
            switch part {
            case let .data(data): sum + data.count
            case let .file(url): sum + (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            }
        }
        let wire = Wire(host: host, port: port)
        defer { wire.close() }
        do {
            try await withTaskCancellationHandler {
                try await wire.open()
                var sent = 0
                func send(_ data: Data) async throws {
                    try Task.checkCancellation()
                    try await wire.send(data)
                    sent += data.count
                    progress(Double(sent) / Double(max(total, 1)))
                }
                for part in parts {
                    switch part {
                    case let .data(data): try await send(data)
                    case let .file(url):
                        let file = try FileHandle(forReadingFrom: url)
                        defer { try? file.close() }
                        while let piece = try file.read(upToCount: 128 * 1024), !piece.isEmpty { try await send(piece) }
                    }
                }
                try await wire.send(Data(), isLast: true)
                // Closing at once can drop what is still on its way.
                try await Task.sleep(for: .seconds(2))
            } onCancel: { wire.close() }
        } catch {
            try Task.checkCancellation()
            throw PrintFailure.unreachable
        }
    }
}

nonisolated extension PrinterStatus {
    /// Its own report: a list of fields, each with its size.
    init?(epson report: Data) {
        let bytes = [UInt8](report)
        guard bytes.starts(with: Array("@BDC ST2\r\n".utf8)), bytes.count > 12 else { return nil }
        self.init()
        var index = 12, state: UInt8?, problem: UInt8?
        while index + 2 <= bytes.count {
            let size = Int(bytes[index + 1])
            guard index + 2 + size <= bytes.count else { break }
            if size > 0 {
                if bytes[index] == 1 { state = bytes[index + 2] }
                if bytes[index] == 2 { problem = bytes[index + 2] }
            }
            index += 2 + size
        }
        guard let state else { return nil }
        isBusy = state != 4 && state != 0
        if state == 0 { need = Self.need(epson: problem) }
    }

    private static func need(epson problem: UInt8?) -> String {
        switch problem {
        case 0x02, 0x1A, 0x25: "La tapa está abierta. Ciérrala."
        case 0x04: "Se atoró una hoja. Sácala con cuidado y vuelve a intentar."
        case 0x05: "Se acabó la tinta. Revisa los tanques."
        case 0x06: "No tiene papel. Ponle hojas."
        case 0x0A, 0x0C, 0x17: "El papel que tiene no es el que elegiste. Cámbialo o elige otro."
        case 0x10, 0x2C: "Hay que cambiar la almohadilla de tinta. Necesita servicio."
        case 0x12: "Jaló dos hojas juntas. Acomoda el papel y vuelve a intentar."
        default: "Tiene un problema. Mira las luces de la impresora."
        }
    }
}
