import CoreGraphics
import Foundation
import Network
import Testing
import UIKit
@testable import Alfonso

@MainActor struct EpsonTests {
    private func row(_ pixels: [[UInt8]], at y: Int = 7) -> Data? {
        let bytes: [UInt8] = pixels.flatMap { $0 + [255] }
        return bytes.withUnsafeBytes { EpsonRaster.row($0, width: pixels.count, at: y) }
    }

    /// What the printer would read from a row.
    private func read(_ command: Data) throws -> (y: Int, pixels: [[UInt8]]) {
        let bytes = [UInt8](command)
        #expect(Array(bytes[0 ..< 2]) == [0x1B, 0x64])
        #expect(Int(bytes[2]) | Int(bytes[3]) << 8 == bytes.count - 10)
        #expect(String(decoding: bytes[6 ..< 10], as: UTF8.self) == "dsnd")
        #expect(Int(bytes[15]) << 8 | Int(bytes[16]) == bytes.count - 17)
        let dots = Array(bytes[17...])
        var pixels: [[UInt8]] = [], index = 0
        if bytes[14] == 0 {
            pixels = stride(from: 0, to: dots.count, by: 3).map { Array(dots[$0 ..< $0 + 3]) }
        } else {
            while index < dots.count {
                let code = Int(dots[index])
                index += 1
                if code > 127 {
                    pixels += Array(repeating: Array(dots[index ..< index + 3]), count: 257 - code)
                    index += 3
                } else {
                    for _ in 0 ... code { pixels.append(Array(dots[index ..< index + 3])); index += 3 }
                }
            }
        }
        return (Int(bytes[12]) << 8 | Int(bytes[13]), pixels)
    }

    @Test func writesRowsThatReadBackTheSame() throws {
        let ink: [UInt8] = [10, 20, 30], white: [UInt8] = [255, 255, 255]
        let rows: [[[UInt8]]] = [
            Array(repeating: ink, count: 300),
            [ink, white, white, white, ink],
            (0 ..< 300).map { [UInt8($0 % 256), 0, 9] },
            [ink],
            [white, ink],
        ]
        for pixels in rows {
            let back = try read(try #require(row(pixels)))
            #expect(back.y == 7)
            #expect(back.pixels == pixels)
        }
        #expect(row(Array(repeating: white, count: 50)) == nil)
    }

    @Test func printsWhereItShouldOnTheSheet() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200), format: format).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 200, height: 200)) }
        let file = try PrintFiles.keep(try #require(image.pngData()), "png")
        let item = try #require(PrintItem(image: file))
        let session = PrintSession(items: [item])
        session.kind = .epson
        session.size = .square
        session.copies = 2
        let print = PrintJob(session, printer: Printer(name: "", host: "h", port: 1, kind: .epson))
        let pages = try await print.writeForEpson()
        #expect(pages.count == 1)
        #expect(print.parts(pages).count == 6)

        let bytes = [UInt8](try Data(contentsOf: pages[0]))
        var index = 10, rows: [(y: Int, pixels: [[UInt8]])] = []
        while index < bytes.count {
            let size = Int(bytes[index + 2]) | Int(bytes[index + 3]) << 8
            let y = size > 6 ? Int(bytes[index + 12]) << 8 | Int(bytes[index + 13]) : 0
            if rows.isEmpty || y == 1900 || index + 10 + size == bytes.count { rows.append(try read(Data(bytes[index ..< index + 10 + size]))) }
            index += 10 + size
        }
        // Ten centimeters in the middle of a letter sheet, at 360 dots per inch.
        let side = 10 / 2.54 * 360
        #expect(abs(Double(rows[0].y) - ((3960 - side) / 2 - 42)) < 2)
        #expect(abs(Double(rows[2].y - rows[0].y) - side) < 3)
        let middle = rows[1].pixels.firstIndex { $0[1] < 128 } ?? 0
        #expect(abs(Double(middle) - ((3060 - side) / 2 - 42)) < 2)
        #expect(rows[0].pixels.count == 2976)
    }

    @Test func offersWhatEachPrinterHas() throws {
        let session = PrintSession(items: [])
        #expect(session.quality == .draft)
        session.kind = .epson
        #expect(session.quality == .normal)
        #expect(PrinterFinder().kind == .canon)
    }

    @Test func saysWhatTheEpsonNeeds() throws {
        func status(_ fields: [UInt8]) -> PrinterStatus? { PrinterStatus(epson: Data("@BDC ST2\r\n".utf8) + Data([UInt8(fields.count), 0] + fields)) }
        let resting = try #require(status([1, 1, 4, 6, 2, 1, 0]))
        #expect(!resting.isBusy && resting.need == nil && resting.inks.isEmpty)
        #expect(try #require(status([1, 1, 3])).isBusy)
        #expect(try #require(status([1, 1, 0, 2, 1, 6])).need == "No tiene papel. Ponle hojas.")
        #expect(PrinterStatus(epson: Data("nada".utf8)) == nil)
    }

    @Test func asksForOneValue() {
        let question = SNMP.question("1.3.6.1.4.1.1248.1")
        #expect([UInt8](question).suffix(12) == [0x06, 0x08, 0x2B, 6, 1, 4, 1, 0x89, 0x60, 1, 5, 0])
        let pair: [UInt8] = [0x30, 7, 0x06, 1, 0x2B, 0x41, 2, 4, 0x56]
        let body: [UInt8] = [2, 1, 1, 2, 1, 0, 2, 1, 0, 0x30, UInt8(pair.count)] + pair
        let message: [UInt8] = [2, 1, 0, 4, 1, 0x70, 0xA2, UInt8(body.count)] + body
        #expect(SNMP.answer(Data([0x30, UInt8(message.count)] + message)) == Data([4, 0x56]))
        #expect(SNMP.answer(Data([1, 2, 3])) == nil)
    }

    // MARK: The scanner

    @Test func scansAPage() async throws {
        let picture = Data([0xFF, 0xD8]) + Data((0 ..< 5000).map { UInt8($0 % 200) }) + Data([0xFF, 0xD9])
        let fake = try await FakeScanner(picture: picture + Data([0xC7, 0xA7]))
        let sizes = Sizes()
        let result = try await EpsonScanner(host: "127.0.0.1", port: fake.port).scan(ScanSettings()) { sizes.add($0.count) }
        #expect(result == picture)
        #expect(sizes.all.count > 1 && sizes.all == sizes.all.sorted())
        let asked = try await fake.finished()
        #expect(asked.contains { $0.contains("#COLC024") && $0.contains("#RSMi0000300") && $0.contains("#ACQi0000000i0000000i0002544i0003510") })
        #expect(asked.suffix(2) == ["FIN ", "unlock"])
    }

    @Test func letsGoOfTheScannerWhenCancelled() async throws {
        let fake = try await FakeScanner(picture: nil)
        let port = fake.port
        let work = Task { try await EpsonScanner(host: "127.0.0.1", port: port).scan(ScanSettings()) { _ in } }
        try await Task.sleep(for: .milliseconds(500))
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try await fake.finished().suffix(3) == ["CAN ", "FIN ", "unlock"])
    }

    @Test func saysWhenSomebodyElseIsScanning() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { $0.start(queue: .global()); $0.cancel() }
        let states = AsyncStream<NWListener.State> { stream in listener.stateUpdateHandler = { stream.yield($0) } }
        listener.start(queue: .global())
        for await state in states { if case .ready = state { break } }
        defer { listener.cancel() }
        let port = Int(try #require(listener.port).rawValue)
        await #expect(throws: ScanFailure.busy) { try await EpsonScanner(host: "127.0.0.1", port: port).scan(ScanSettings()) { _ in } }
    }

    @Test func saysWhenTheScannerIsNotThere() async {
        await #expect(throws: ScanFailure.unreachable) { try await EpsonScanner(host: "127.0.0.1", port: 9).scan(ScanSettings()) { _ in } }
    }

    @Test func keepsThePagesWhenTheScreenIsMadeAgain() throws {
        _ = ScanStore()
        let file = ScanFiles.new("jpg")
        try Data([1]).write(to: file)
        _ = ScanStore()
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func keepsOnlyTheSheet() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 1400), format: format).jpegData(withCompressionQuality: 0.95) { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1000, height: 1400))
            UIColor.red.setFill()
            context.fill(CGRect(x: 200, y: 140, width: 600, height: 700))
        }
        let whole = ScanFiles.new("jpg")
        try data.write(to: whole)
        let corners = ScannedPage.Corners(topLeft: CGPoint(x: 0.2, y: 0.9), topRight: CGPoint(x: 0.8, y: 0.9), bottomLeft: CGPoint(x: 0.2, y: 0.4), bottomRight: CGPoint(x: 0.8, y: 0.4))
        let image = try #require(ScannedPage.crop(whole, to: corners).flatMap { ScannedPage.thumbnail($0, side: 700) })
        #expect(abs(image.width - 600) < 3 && abs(image.height - 700) < 3)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[0] > 200 && pixel[1] < 60)
    }

    @Test func makesAPDFAtRealSize() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 1272, height: 1755), format: format).jpegData(withCompressionQuality: 0.8) { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 1272, height: 1755)) }
        var page = try await ScannedPage.read(data, dpi: 150)
        page.isCropped = false
        var turned = page
        turned.turns = 1
        let document = try #require(CGPDFDocument(try await ScannedPage.pdf([page, turned], name: "prueba") as CFURL))
        #expect(document.numberOfPages == 2)
        for (number, size) in [(1, CGSize(width: 610.56, height: 842.4)), (2, CGSize(width: 842.4, height: 610.56))] {
            let box = try #require(document.page(at: number)).getBoxRect(.mediaBox)
            #expect(abs(box.width - size.width) < 0.1 && abs(box.height - size.height) < 0.1)
        }
        let image = try #require(UIImage(contentsOfFile: try await turned.image().path(percentEncoded: false)))
        #expect(image.size == CGSize(width: 1755, height: 1272))
    }
}

private nonisolated final class Sizes: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []
    var all: [Int] { lock.withLock { values } }
    func add(_ value: Int) { lock.withLock { values.append(value) } }
}

/// Answers like the real one. Without a picture it never finishes the page.
private nonisolated final class FakeScanner: @unchecked Sendable {
    let port: Int
    private let listener: NWListener
    private let task: Task<[String], any Error>

    init(picture: Data?) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let connections = AsyncStream<NWConnection> { stream in listener.newConnectionHandler = { stream.yield($0) } }
        let states = AsyncStream<NWListener.State> { stream in listener.stateUpdateHandler = { stream.yield($0) } }
        listener.start(queue: .global())
        for await state in states { if case .ready = state { break } }
        self.listener = listener
        port = Int(listener.port!.rawValue)
        task = Task {
            for await connection in connections { return try await Self.serve(connection, picture) }
            return []
        }
    }

    func finished() async throws -> [String] { defer { listener.cancel() }; return try await task.value }

    private static func serve(_ connection: NWConnection, _ picture: Data?) async throws -> [String] {
        connection.start(queue: .global())
        func read(_ count: Int) async throws -> Data {
            guard count > 0 else { return Data() }
            return try await withCheckedThrowingContinuation { done in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    if let data, data.count == count { done.resume(returning: data) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                }
            }
        }
        func number(_ data: Data) -> Int { data.reduce(0) { $0 << 8 | Int($1) } }
        func answer(_ kind: [UInt8], _ data: Data) {
            var packet = Data("IS".utf8)
            packet += kind + [0, 12]
            packet += withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
            packet += [0, 0] as [UInt8]
            connection.send(content: packet + data, completion: .idempotent)
        }
        func reply(_ name: String, _ size: Int = 0, _ facts: String = "") { answer([0xA0, 0], Data((name + "x" + String(format: "%07X", size) + facts).padding(toLength: 64, withPad: "#---", startingAt: 0).utf8)) }

        var asked: [String] = [], left = picture ?? Data(), next = Data()
        answer([0x80, 0], Data([1, 4, 0, 0, 0]))
        while true {
            let header = [UInt8](try await read(12)), body = try await read(number(Data(header[6 ..< 10])))
            if header[2] == 0x21 {
                if header[3] == 1 { asked.append("unlock"); connection.cancel(); return asked }
                answer([0xA1, 0], Data([6]))
                continue
            }
            let text = String(decoding: body.dropFirst(8), as: UTF8.self)
            if text == "\u{1C}X" { answer([0xA0, 0], Data([6])); continue }
            if text.isEmpty { answer([0xA0, 0], next); continue }
            if text.hasPrefix("#FB") { asked.append(text); reply("PARA", 0, "#parOK  "); continue }
            let name = String(text.prefix(4))
            if name != "IMG " { asked.append(name) }
            switch name {
            case "PARA": answer([0xA0, 0], Data())
            case "IMG ":
                guard picture != nil else { reply(name); continue }
                next = Data(left.prefix(1536))
                left = Data(left.dropFirst(1536))
                reply(name, next.count, next.isEmpty ? "#peni0002544i0003510" : "#typIMGA")
            default: reply(name)
            }
        }
    }
}
