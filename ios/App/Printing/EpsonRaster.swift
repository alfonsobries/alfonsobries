import CoreGraphics
import Foundation

/// Writes pages in ESC/P-R, the language of Epson's home printers: plain dots,
/// row by row, with the runs of equal ones written once.
nonisolated struct EpsonRaster {
    static let dpi = 360
    private static let bandRows = 240

    let paper: Paper
    let quality: PrintQuality
    let isColor: Bool

    /// Everything in dots. Without margins, the picture goes past the edges of
    /// the paper, or a sheet that moves a little shows a white line.
    struct Sheet: Equatable {
        let paper: (width: Int, height: Int)
        let area: (x: Int, y: Int, width: Int, height: Int)

        init(_ kind: Paper) {
            switch kind {
            case .letter: (paper, area) = ((3060, 3960), (42, 42, 2976, 3876))
            case .legal: (paper, area) = ((3060, 5040), (42, 42, 2976, 4956))
            case .photo4x6: (paper, area) = ((1440, 2160), (-36, -42, 1512, 2272))
            case .photo5x7: (paper, area) = ((1800, 2522), (-36, -42, 1872, 2634))
            }
        }

        static func == (a: Sheet, b: Sheet) -> Bool { a.paper == b.paper && a.area == b.area }
    }

    var sheet: Sheet { Sheet(paper) }

    private static let reset = Data([0x1B, 0x40])
    private static let enterRemote = Data([0x1B, 0x28, 0x52, 8, 0, 0]) + Data("REMOTE1".utf8)
    private static let leaveRemote = Data([0x1B, 0, 0, 0])

    var start: Data {
        let sheet = sheet
        var data = Data([0, 0, 0, 0x1B, 1]) + Data("@EJL 1284.4\n@EJL     \n".utf8) + Self.reset + Self.enterRemote
        data += Self.remote("JS", [0, 0, 0, 0])
        data += Self.remote("JH", [0, 0, 0, 0, 0, 0] + Array("ESCPRLib".utf8))
        data += Self.remote("HD", [0, 3, 4])
        // Whatever paper it has.
        data += Self.remote("PP", [0, 1, 0xFF])
        data += Self.leaveRemote
        data += Data([0x1B, 0x28, 0x52, 6, 0, 0]) + Data("ESCPR".utf8)
        let media: UInt8 = paper.isPhoto ? 0x0B : 0, level: UInt8 = switch quality { case .draft: 0; case .normal: 1; case .high: 2 }
        data += Self.command("q", "setq", Data([media, level, isColor ? 0 : 1, 0, 0, 0, 0, 0, 0]))
        let job = Self.long(sheet.paper.width) + Self.long(sheet.paper.height) + Self.short(sheet.area.y) + Self.short(sheet.area.x) + Self.long(sheet.area.width) + Self.long(sheet.area.height)
        return data + Self.command("j", "setj", job + Data([0, 0]))
    }

    static func endPage(isLast: Bool) -> Data { command("p", "endp", Data([isLast ? 0 : 1])) }

    static var end: Data { command("j", "endj") + reset + enterRemote + remote("JE", [0]) + leaveRemote }

    /// `draw` gets a context measured in points, with the origin at the top
    /// left of the paper.
    func write(to file: FileHandle, draw: (CGContext) throws -> Void) throws {
        let sheet = sheet, width = sheet.area.width, stride = width * 4
        try file.write(contentsOf: Self.command("p", "sttp"))
        let points = paper.size
        // What has no margins stretches to cover what goes past the edges.
        let covered = paper.isPhoto ? CGSize(width: CGFloat(width), height: CGFloat(sheet.area.height)) : CGSize(width: CGFloat(sheet.paper.width), height: CGFloat(sheet.paper.height))
        let origin = paper.isPhoto ? CGPoint.zero : CGPoint(x: sheet.area.x, y: sheet.area.y)

        for top in Swift.stride(from: 0, to: sheet.area.height, by: Self.bandRows) {
            try Task.checkCancellation()
            try autoreleasepool {
                let rows = min(Self.bandRows, sheet.area.height - top)
                guard let context = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let base = context.data else { throw PrintFailure.unreadable }
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: rows))
                context.interpolationQuality = .high
                context.translateBy(x: -origin.x, y: CGFloat(rows + top) + origin.y)
                context.scaleBy(x: covered.width / points.width, y: -covered.height / points.height)
                try draw(context)
                context.flush()

                let pixels = UnsafeRawBufferPointer(start: base, count: stride * rows)
                var band = Data()
                for row in 0 ..< rows {
                    let line = UnsafeRawBufferPointer(rebasing: pixels[row * stride ..< (row + 1) * stride])
                    if let command = Self.row(line, width: width, at: top + row) { band += command }
                }
                try file.write(contentsOf: band)
            }
        }
    }

    /// One row of four-byte pixels, or nothing when it is all white.
    static func row(_ line: UnsafeRawBufferPointer, width: Int, at y: Int) -> Data? {
        func same(_ a: Int, _ b: Int) -> Bool { line[a * 4] == line[b * 4] && line[a * 4 + 1] == line[b * 4 + 1] && line[a * 4 + 2] == line[b * 4 + 2] }
        func isWhite(_ x: Int) -> Bool { line[x * 4] == 255 && line[x * 4 + 1] == 255 && line[x * 4 + 2] == 255 }
        guard !(0 ..< width).allSatisfy(isWhite) else { return nil }

        let plain = width * 3
        var packed: [UInt8] = []
        packed.reserveCapacity(plain + 1)
        var x = 0
        while x < width, packed.count <= plain {
            var run = 1
            while run < 129, x + run < width, same(x, x + run) { run += 1 }
            if run > 1 {
                packed.append(UInt8(257 - run))
                packed += [line[x * 4], line[x * 4 + 1], line[x * 4 + 2]]
            } else {
                while run < 128, x + run < width, x + run + 1 == width || !same(x + run, x + run + 1) { run += 1 }
                packed.append(UInt8(run - 1))
                for column in x ..< x + run { packed += [line[column * 4], line[column * 4 + 1], line[column * 4 + 2]] }
            }
            x += run
        }
        let isPacked = packed.count <= plain
        let dots = isPacked ? packed : (0 ..< width).flatMap { [line[$0 * 4], line[$0 * 4 + 1], line[$0 * 4 + 2]] }
        return command("d", "dsnd", short(0) + short(y) + Data([isPacked ? 1 : 0]) + short(dots.count) + Data(dots))
    }

    private static func command(_ group: Character, _ name: String, _ values: Data = Data()) -> Data {
        Data([0x1B, group.asciiValue!]) + withUnsafeBytes(of: UInt32(values.count).littleEndian) { Data($0) } + Data(name.utf8) + values
    }

    private static func remote(_ name: String, _ values: [UInt8]) -> Data { Data(name.utf8) + Data([UInt8(values.count), 0] + values) }
    private static func short(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(truncatingIfNeeded: value).bigEndian) { Data($0) } }
    private static func long(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
}
