// Draws its argument as a QR code in the terminal.
import CoreImage
import Foundation

let filter = CIFilter(name: "CIQRCodeGenerator")!
filter.setValue(Data(CommandLine.arguments[1].utf8), forKey: "inputMessage")
filter.setValue("L", forKey: "inputCorrectionLevel")
let image = filter.outputImage!
let side = Int(image.extent.width)
var pixels = [UInt8](repeating: 255, count: side * side)
CIContext().render(image, toBitmap: &pixels, rowBytes: side, bounds: image.extent, format: .R8, colorSpace: nil)

/// Readers need an empty margin around the code.
let margin = 3

func isLight(_ row: Int, _ column: Int) -> Bool {
    guard (0 ..< side).contains(row), (0 ..< side).contains(column) else { return true }
    return pixels[row * side + column] > 127
}

// White on black whatever the terminal's colors, two rows per line.
for row in stride(from: -margin, to: side + margin, by: 2) {
    let line = (-margin ..< side + margin).map { column in
        switch (isLight(row, column), isLight(row + 1, column)) {
        case (true, true): "█"
        case (true, false): "▀"
        case (false, true): "▄"
        case (false, false): " "
        }
    }
    print("\u{1B}[97;40m\(line.joined())\u{1B}[0m")
}
