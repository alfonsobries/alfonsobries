import CoreGraphics
import Foundation

/// Writes pages in the format AirPrint printers take, a band at a time so a
/// whole sheet never has to fit in memory.
nonisolated final class AppleRaster {
    enum Failure: Error { case cannotWrite, cannotDraw }

    /// The only resolution the wire format has to carry.
    static let dpi = 600
    private static let bandRows = 240

    private let file: FileHandle
    private let isColor: Bool
    private let quality: Int
    /// How many printed dots each drawn pixel covers per side.
    private let step: Int

    /// Appends to a file that may already start with the request.
    init(file: FileHandle, pages: Int, isColor: Bool, quality: Int, step: Int) throws {
        self.file = file
        self.isColor = isColor
        self.quality = quality
        self.step = step
        try file.write(contentsOf: Data("UNIRAST\0".utf8) + Self.bytes(pages))
    }

    /// `draw` gets a context measured in points, with the origin at the top left.
    func addPage(size: CGSize, draw: (CGContext) throws -> Void) throws {
        let width = Int((size.width / 72 * CGFloat(Self.dpi)).rounded()), height = Int((size.height / 72 * CGFloat(Self.dpi)).rounded())
        var header = Data([isColor ? 24 : 8, isColor ? 1 : 0, 1, UInt8(quality)])
        header.append(Data(count: 8))
        header.append(Self.bytes(width) + Self.bytes(height) + Self.bytes(Self.dpi))
        header.append(Data(count: 8))
        try file.write(contentsOf: header)

        let columns = (width + step - 1) / step, rows = (height + step - 1) / step
        let sample = isColor ? 4 : 1
        let stride = columns * sample
        let scale = CGFloat(Self.dpi) / 72 / CGFloat(step)
        let space = isColor ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        let info = isColor ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue
        var top = 0

        while top < rows {
            try autoreleasepool {
                let count = min(Self.bandRows, rows - top)
                guard let context = CGContext(data: nil, width: columns, height: count, bitsPerComponent: 8, bytesPerRow: stride, space: space, bitmapInfo: info), let base = context.data else { throw Failure.cannotDraw }
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: columns, height: count))
                context.interpolationQuality = .high
                context.translateBy(x: 0, y: CGFloat(count + top))
                context.scaleBy(x: scale, y: -scale)
                try draw(context)
                context.flush()

                let pixels = UnsafeRawBufferPointer(start: base, count: stride * count)
                try file.write(contentsOf: Self.encode(pixels, stride: stride, rows: count, sample: sample, width: width, step: step, lines: min(height, (top + count) * step) - top * step))
                top += count
            }
        }
    }

    /// Each line says how many times it repeats, and inside it runs of equal
    /// pixels are written once.
    private static func encode(_ pixels: UnsafeRawBufferPointer, stride: Int, rows: Int, sample: Int, width: Int, step: Int, lines: Int) -> Data {
        var out = Data(capacity: pixels.count / 4)
        var line: [UInt8] = []
        line.reserveCapacity(width * 4)
        let kept = min(sample, 3)
        var row = 0

        while row < rows {
            let start = row * stride
            var same = 1
            while row + same < rows, memcmp(pixels.baseAddress! + start, pixels.baseAddress! + start + same * stride, stride) == 0 { same += 1 }

            line.removeAll(keepingCapacity: true)
            func equal(_ a: Int, _ b: Int) -> Bool {
                for offset in 0 ..< kept where pixels[start + a * sample + offset] != pixels[start + b * sample + offset] { return false }
                return true
            }
            func pixel(_ column: Int) { for offset in 0 ..< kept { line.append(pixels[start + column * sample + offset]) } }

            var x = 0
            while x < width {
                var run = 1
                while run < 128, x + run < width, equal(x / step, (x + run) / step) { run += 1 }
                if run > 1 {
                    line.append(UInt8(run - 1))
                    pixel(x / step)
                    x += run
                    continue
                }
                var count = 1
                while count < 128, x + count < width, x + count + 1 >= width || !equal((x + count) / step, (x + count + 1) / step) { count += 1 }
                if count == 1 {
                    line.append(0)
                    pixel(x / step)
                } else {
                    line.append(UInt8(257 - count))
                    for column in x ..< x + count { pixel(column / step) }
                }
                x += count
            }

            var pending = min(same * step, lines - row * step)
            while pending > 0 {
                let times = min(256, pending)
                out.append(UInt8(times - 1))
                out.append(contentsOf: line)
                pending -= times
            }
            row += same
        }
        return out
    }

    private static func bytes(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
}
