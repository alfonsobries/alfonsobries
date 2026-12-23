import CoreGraphics
import Foundation

nonisolated extension CGFloat {
    static let pointsPerCentimeter: CGFloat = 72 / 2.54
}

nonisolated extension CGSize {
    var turned: CGSize { CGSize(width: height, height: width) }
    var ratio: CGFloat { height > 0 ? width / height : 1 }
}

/// What is loaded in the printer.
nonisolated enum Paper: String, CaseIterable, Identifiable {
    case letter, legal, photo4x6, photo5x7

    var id: String { rawValue }

    var name: String {
        switch self {
        case .letter: "Carta"
        case .legal: "Oficio"
        case .photo4x6: "Foto 10 × 15"
        case .photo5x7: "Foto 13 × 18"
        }
    }

    /// Hundredths of a millimeter, as the printer counts.
    var units: (width: Int, height: Int) {
        switch self {
        case .letter: (21590, 27940)
        case .legal: (21590, 35560)
        case .photo4x6: (10160, 15240)
        case .photo5x7: (12700, 17780)
        }
    }

    var isPhoto: Bool { self == .photo4x6 || self == .photo5x7 }
    var size: CGSize { CGSize(width: CGFloat(units.width) / 2540 * 72, height: CGFloat(units.height) / 2540 * 72) }

    /// The printer can't put ink here. Photo paper prints to the edge.
    var margins: (vertical: Int, horizontal: Int) { isPhoto ? (0, 0) : (500, 640) }

    /// A little inside the margins, so a cut line never falls on them.
    var inset: CGFloat { isPhoto ? 0 : 0.65 * .pointsPerCentimeter }
}

/// How big it comes out.
nonisolated enum PrintSize: Hashable, Identifiable {
    case sheet, photo, large, half, square, wallet, id, custom(width: Double, height: Double)

    static let presets: [PrintSize] = [.sheet, .photo, .large, .half, .square, .wallet, .id]

    var id: String { name }

    var name: String {
        switch self {
        case .sheet: "Toda la hoja"
        case .photo: "Foto"
        case .large: "Foto grande"
        case .half: "Media hoja"
        case .square: "Cuadrada"
        case .wallet: "Cartera"
        case .id: "Infantil"
        case .custom: "A tu medida"
        }
    }

    var detail: String {
        guard let size = centimeters else { return "Lo más grande" }
        return "\(Self.text(size.width)) × \(Self.text(size.height)) cm"
    }

    var centimeters: CGSize? {
        switch self {
        case .sheet: nil
        case .photo: CGSize(width: 10, height: 15)
        case .large: CGSize(width: 13, height: 18)
        case .half: CGSize(width: 13.5, height: 20)
        case .square: CGSize(width: 10, height: 10)
        case .wallet: CGSize(width: 6.4, height: 8.9)
        case .id: CGSize(width: 2.5, height: 3)
        case let .custom(width, height): CGSize(width: width, height: height)
        }
    }

    var points: CGSize? { centimeters.map { CGSize(width: $0.width * .pointsPerCentimeter, height: $0.height * .pointsPerCentimeter) } }

    static func text(_ value: CGFloat) -> String { Double(value).formatted(.number.locale(Format.locale).precision(.fractionLength(0 ... 1))) }
}

nonisolated enum PrintQuality: Int, CaseIterable, Identifiable {
    case draft = 3, normal = 4, high = 5

    var id: Int { rawValue }
    var name: String { switch self { case .draft: "Borrador"; case .normal: "Normal"; case .high: "Alta" } }
    /// A draft doesn't show the difference and travels four times lighter.
    var step: Int { self == .draft ? 2 : 1 }
}

/// How one photo or page was turned and cropped. The crop is a fraction of the
/// content as it looks after turning it.
nonisolated struct Adjustment: Equatable {
    var turns = 0
    var crop: CGRect?
    /// Leaves white at the sides instead of cutting anything off.
    var isWhole = false

    /// The part that prints, for content of this ratio in a frame of that one.
    func region(content: CGFloat, frame: CGFloat?) -> CGRect {
        if let crop { return crop }
        guard let frame, !isWhole else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return Self.centered(content: content, frame: frame)
    }

    /// The largest crop with the frame's shape.
    static func centered(content: CGFloat, frame: CGFloat) -> CGRect {
        let width = min(1, frame / content), height = min(1, content / frame)
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }
}

/// Where each photo or page goes. Everything is in points from the top left.
nonisolated struct PrintLayout: Equatable {
    struct Placement: Equatable {
        let item: Int
        let frame: CGRect
        /// Lying on its side so more of them fit.
        let isTurned: Bool
    }

    struct Sheet: Equatable {
        let size: CGSize
        /// Wider than tall: the printer gets it on its side.
        let isLandscape: Bool
        let placements: [Placement]
    }

    var sheets: [Sheet] = []
    /// How many fit in one sheet.
    var capacity = 1

    static let gap = 0.2 * CGFloat.pointsPerCentimeter

    /// `ratios` are the shapes of the items after turning them. `order` says
    /// which item goes in each place, with repetitions for the copies.
    init(ratios: [CGFloat], copies: Int, size: PrintSize, paper: Paper, isTogether: Bool, offset: CGSize = .zero) {
        let page = paper.size
        let area = CGRect(origin: .zero, size: page).insetBy(dx: paper.inset, dy: paper.inset)

        let total = isTogether ? ratios.count * copies : ratios.count
        if size == .sheet, !paper.isPhoto {
            capacity = Self.mostPerSheet
            if isTogether, total > 1 {
                let order = ratios.flatMap { Array(repeating: $0, count: copies) }
                sheets = stride(from: 0, to: total, by: capacity).map { start in
                    Self.collage(Array(order[start ..< min(start + capacity, total)]), on: page, inset: paper.inset) { (start + $0) / copies }
                }
                return
            }
        }

        guard let frame = size.points, !paper.isPhoto else {
            sheets = ratios.indices.map { index in
                let isLandscape = ratios[index] > 1
                let sheet = isLandscape ? page.turned : page
                return Sheet(size: sheet, isLandscape: isLandscape, placements: [Placement(item: index, frame: CGRect(origin: .zero, size: sheet).insetBy(dx: paper.inset, dy: paper.inset), isTurned: false)])
            }
            return
        }

        let gap = Self.gap
        let upright = Self.grid(frame, in: area), lying = Self.grid(frame.turned, in: area)
        let isLying = lying.count > upright.count
        let cell = isLying ? frame.turned : frame
        let grid = isLying ? lying : upright
        capacity = max(1, grid.count)

        let order = isTogether ? ratios.indices.flatMap { Array(repeating: $0, count: copies) } : Array(ratios.indices)
        let perSheet = isTogether ? capacity : 1

        sheets = stride(from: 0, to: order.count, by: perSheet).map { start in
            let group = Array(order[start ..< min(start + perSheet, order.count)])
            if group.count == 1 {
                let isWide = ratios[group[0]] > 1
                var own = isWide == (frame.ratio > 1) ? frame : frame.turned
                // A size that only fits standing stays standing.
                if own.width > area.width + 0.5 || own.height > area.height + 0.5 { own = own.turned }
                let isTurned = (own.ratio > 1) != isWide && frame.ratio != 1
                let x = min(max(page.width / 2 - own.width / 2 + offset.width, area.minX), max(area.minX, area.maxX - own.width))
                let y = min(max(page.height / 2 - own.height / 2 + offset.height, area.minY), max(area.minY, area.maxY - own.height))
                return Sheet(size: page, isLandscape: false, placements: [Placement(item: group[0], frame: CGRect(origin: CGPoint(x: x, y: y), size: own), isTurned: isTurned)])
            }
            let rows = (group.count + grid.columns - 1) / grid.columns
            let used = CGSize(width: CGFloat(grid.columns) * (cell.width + gap) - gap, height: CGFloat(rows) * (cell.height + gap) - gap)
            // A full sheet is centered; a partial one starts at the top, to save the rest.
            let origin = CGPoint(x: page.width / 2 - used.width / 2, y: group.count == capacity ? page.height / 2 - used.height / 2 : area.minY)
            return Sheet(size: page, isLandscape: false, placements: group.enumerated().map { position, item in
                let column = position % grid.columns, row = position / grid.columns
                let place = CGRect(x: origin.x + CGFloat(column) * (cell.width + gap), y: origin.y + CGFloat(row) * (cell.height + gap), width: cell.width, height: cell.height)
                return Placement(item: item, frame: place, isTurned: (ratios[item] > 1) != (cell.ratio > 1) && cell.ratio != 1)
            })
        }
    }

    /// More than this and they are too small to look at.
    private static let mostPerSheet = 9

    /// Shares the sheet among a few, in the rows and the direction that let
    /// them be largest.
    private static func collage(_ ratios: [CGFloat], on page: CGSize, inset: CGFloat, item: (Int) -> Int) -> Sheet {
        var best: (score: CGFloat, sheet: Sheet)?
        for isLandscape in [false, true] {
            let size = isLandscape ? page.turned : page
            let area = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            for columns in 1 ... ratios.count {
                let rows = (ratios.count + columns - 1) / columns
                let cell = CGSize(width: (area.width - CGFloat(columns - 1) * gap) / CGFloat(columns), height: (area.height - CGFloat(rows - 1) * gap) / CGFloat(rows))
                let score: CGFloat = ratios.reduce(0) { total, ratio in
                    let width = min(cell.width, cell.height * ratio)
                    return total + width * width / ratio
                }
                guard score > (best?.score ?? 0) * 1.001 else { continue }
                let placements = ratios.indices.map { index in
                    Placement(item: item(index), frame: CGRect(x: area.minX + CGFloat(index % columns) * (cell.width + gap), y: area.minY + CGFloat(index / columns) * (cell.height + gap), width: cell.width, height: cell.height), isTurned: false)
                }
                best = (score, Sheet(size: size, isLandscape: isLandscape, placements: placements))
            }
        }
        return best!.sheet
    }

    private static func grid(_ cell: CGSize, in area: CGRect) -> (columns: Int, count: Int) {
        let columns = Int((area.width + gap + 0.5) / (cell.width + gap)), rows = Int((area.height + gap + 0.5) / (cell.height + gap))
        return (max(columns, 1), columns * rows)
    }
}
