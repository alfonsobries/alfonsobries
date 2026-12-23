import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Alfonso

@MainActor struct PrintingTests {
    private let cm = CGFloat.pointsPerCentimeter

    /// Red on the left half, blue on the right, twice as wide as tall.
    private func photo(width: Int = 400, height: Int = 200) throws -> PrintItem {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            UIColor.blue.setFill()
            context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        }
        let file = try PrintFiles.keep(try #require(image.pngData()), "png")
        return try #require(PrintItem(image: file))
    }

    /// Reads back what would reach the printer.
    private struct Raster {
        var width = 0, height = 0, samples = 0, quality = 0
        var pixels: [UInt8] = []

        static func pages(_ data: Data) throws -> [Raster] {
            let bytes = [UInt8](data)
            var index = try #require(data.range(of: Data("UNIRAST\0".utf8))).upperBound
            func number() -> Int { defer { index += 4 }; return bytes[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) } }
            return (0 ..< number()).map { _ in
                var page = Raster()
                page.samples = Int(bytes[index]) / 8
                page.quality = Int(bytes[index + 3])
                index += 12
                page.width = number()
                page.height = number()
                index += 12
                page.pixels.reserveCapacity(page.width * page.height * page.samples)
                var rows = 0
                while rows < page.height {
                    let times = Int(bytes[index]) + 1
                    index += 1
                    var line: [UInt8] = []
                    while line.count < page.width * page.samples {
                        let code = Int(bytes[index])
                        index += 1
                        if code < 128 {
                            for _ in 0 ... code { line += bytes[index ..< index + page.samples] }
                            index += page.samples
                        } else {
                            let count = (257 - code) * page.samples
                            line += bytes[index ..< index + count]
                            index += count
                        }
                    }
                    for _ in 0 ..< times { page.pixels += line }
                    rows += times
                }
                return page
            }
        }

        /// A photo fills the printable area; the margins are put back around it.
        static func photo(_ data: Data) throws -> Raster {
            let start = try #require(data.range(of: Data([0xFF, 0xD8, 0xFF]))).lowerBound
            let image = try #require(UIImage(data: data[start...])?.cgImage)
            var page = Raster(width: 5100, height: 6600, samples: 4)
            let context = try #require(CGContext(data: nil, width: 5100, height: 6600, bitsPerComponent: 8, bytesPerRow: 5100 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 5100, height: 6600))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: 5100, height: 6600).insetBy(dx: 0.64 / 2.54 * 600, dy: 0.5 / 2.54 * 600))
            page.pixels = Array(UnsafeRawBufferPointer(start: try #require(context.data), count: 5100 * 6600 * 4))
            return page
        }

        /// The color at a distance from the top left, in centimeters.
        func color(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let start = (Int(y / 2.54 * 600) * width + Int(x / 2.54 * 600)) * samples
            return pixels[start ..< start + min(samples, 3)].map(Int.init)
        }
    }

    private func printed(_ session: PrintSession) async throws -> Raster {
        let files = try await PrintJob(session, printer: Printer(name: "Prueba", host: "127.0.0.1", port: 631)).write()
        let data = try Data(contentsOf: try #require(files.first))
        #expect(data.count < 3_000_000)
        return session.isDocument ? try #require(try Raster.pages(data).first) : try Raster.photo(data)
    }

    private func isWhite(_ color: [Int]) -> Bool { color.allSatisfy { $0 > 245 } }
    private func isRed(_ color: [Int]) -> Bool { color[0] > 200 && color[2] < 80 }
    private func isBlue(_ color: [Int]) -> Bool { color[2] > 200 && color[0] < 80 }

    @Test func startsReadyToPrintInDraftAndColor() throws {
        let session = PrintSession(items: [try photo()])
        #expect(session.size == .photo)
        #expect(session.quality == .draft)
        #expect(session.isColor)
        #expect(session.paper == .letter)
        #expect(session.sheetCount == 1)
    }

    @Test func printsAPhotoAtItsRealSize() async throws {
        let session = PrintSession(items: [try photo()])
        let page = try await printed(session)
        // 15 × 10 cm in the middle of a letter sheet.
        let left = (21.59 - 15) / 2, top = (27.94 - 10) / 2
        #expect(isWhite(page.color(left - 0.1, 14)))
        #expect(isRed(page.color(left + 0.1, 14)))
        #expect(isBlue(page.color(left + 14.9, 14)))
        #expect(isWhite(page.color(left + 15.1, 14)))
        #expect(isWhite(page.color(8, top - 0.1)))
        #expect(isRed(page.color(8, top + 0.1)))
        #expect(isRed(page.color(8, top + 9.9)))
        #expect(isWhite(page.color(8, top + 10.1)))
    }

    @Test func standsLandscapeSheetsUp() async throws {
        let session = PrintSession(items: [try photo()])
        session.size = .sheet
        let sheet = try #require(session.layout.sheets.first)
        #expect(sheet.isLandscape)
        let page = try await printed(session)
        #expect(isRed(page.color(10.8, 3)))
        #expect(isBlue(page.color(10.8, 25)))
    }

    @Test func turnsAndCropsWhatPrints() async throws {
        let session = PrintSession(items: [try photo()])
        session.size = .square
        // Only the right half, then a quarter turn.
        session.adjust(0, Adjustment(turns: 0, crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        session.turn(0)
        #expect(session.adjustments[0].crop == CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
        let page = try await printed(session)
        #expect(isBlue(page.color(6.2, 9.4)))
        #expect(isBlue(page.color(15.4, 18.5)))
    }

    @Test func printsInOneInk() async throws {
        let session = PrintSession(items: [try photo()])
        session.isColor = false
        session.chosenQuality = .high
        let color = try await printed(session).color(8, 14)
        #expect(color[0] == color[1] && color[1] == color[2] && (1 ... 254).contains(color[0]))
        let request = String(decoding: PrintJob(session, printer: Printer(name: "", host: "h", port: 1)).request(.photo).data, as: UTF8.self)
        #expect(request.contains("monochrome"))
    }

    /// A black square of 10 cm, 3 cm from the corner of a letter page.
    @Test func printsDocumentsSharpAndInPlace() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Paper.letter.size)).pdfData { context in
            context.beginPage()
            context.fill(CGRect(x: 3 * cm, y: 3 * cm, width: 10 * cm, height: 10 * cm))
        }
        let session = PrintSession(items: try await PrintLoader.load([try PrintFiles.keep(data, "pdf")]))
        for quality in PrintQuality.allCases {
            session.chosenQuality = quality
            let page = try await printed(session)
            #expect((page.width, page.height, page.quality) == (5100, 6600, quality.rawValue))
            // The page shrinks a little to clear the margins.
            let scale = (21.59 - 1.3) / 21.59, top = (27.94 - 27.94 * scale) / 2
            #expect(page.color(0.65 + 3 * scale - 0.05, 8) == [255, 255, 255])
            #expect(page.color(0.65 + 3 * scale + 0.05, 8) == [0, 0, 0])
            #expect(page.color(8, top + 13 * scale - 0.05) == [0, 0, 0])
            #expect(page.color(8, top + 13 * scale + 0.05) == [255, 255, 255])
        }
    }

    @Test func sendsPhotosOneSheetAtATime() async throws {
        let session = PrintSession(items: [try photo(), try photo(), try photo()])
        let printer = Printer(name: "", host: "h", port: 1)
        #expect(try await PrintJob(session, printer: printer).write().count == 3)
        session.isTogether = true
        #expect(try await PrintJob(session, printer: printer).write().count == 2)
    }

    @Test func putsAsManyAsFitOnlyWhenAsked() throws {
        let session = PrintSession(items: [try photo()])
        #expect(!session.canShareSheet)
        session.copies = 2
        #expect(session.canShareSheet)
        #expect(session.sheetCount == 2)
        session.isTogether = true
        #expect(session.sheetCount == 1)
        session.size = .wallet
        session.copies = 9
        #expect(session.layout.capacity == 8)
        #expect(session.sheetCount == 2)
        session.loadedPaper = .photo4x6
        #expect(!session.canShareSheet)
        #expect(session.sheetCount == 9)
    }

    @Test func sharesAWholeSheetAmongSeveral() throws {
        let session = PrintSession(items: [try photo(), try photo(width: 200, height: 400), try photo()])
        #expect(session.sheetCount == 3)
        session.size = .sheet
        session.isTogether = true
        #expect(session.sheetCount == 1)
        #expect(session.layout.sheets[0].placements.map(\.item) == [0, 1, 2])
        session.copies = 4
        #expect(session.layout.sheets.map(\.placements.count) == [9, 3])
        #expect(session.layout.sheets[1].placements.map(\.item) == [2, 2, 2])
        // Two standing pages read best side by side.
        let pages = PrintLayout(ratios: [0.77, 0.77], copies: 1, size: .sheet, paper: .letter, isTogether: true)
        #expect(pages.sheets[0].isLandscape)
    }

    @Test(arguments: PrintSize.presets) func keepsEveryPhotoInsideTheMargins(size: PrintSize) {
        for paper in [Paper.letter, .legal] {
            for ratio in [CGFloat(0.5), 1, 1.8] {
                for copies in [1, 2, 7] {
                    let layout = PrintLayout(ratios: [ratio, 1 / ratio], copies: copies, size: size, paper: paper, isTogether: true, offset: CGSize(width: 900, height: -900))
                    for sheet in layout.sheets {
                        let area = CGRect(origin: .zero, size: sheet.size).insetBy(dx: 0.63 * cm, dy: 0.5 * cm)
                        for placement in sheet.placements {
                            #expect(area.contains(placement.frame), "\(size.name) \(paper.name) \(copies)")
                            #expect(!sheet.placements.contains { $0 != placement && $0.frame.intersects(placement.frame) })
                        }
                    }
                }
            }
        }
    }

    @Test func fillsPhotoPaperToTheEdge() throws {
        let session = PrintSession(items: [try photo()])
        session.loadedPaper = .photo4x6
        #expect(session.quality == .high)
        let sheet = try #require(session.layout.sheets.first)
        #expect(sheet.placements[0].frame == CGRect(origin: .zero, size: sheet.size))
        #expect(sheet.isLandscape)
        session.chosenPaper = .letter
        #expect(session.quality == .draft)
    }

    @Test func printsOnlyTheChosenPages() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Paper.letter.size)).pdfData { context in
            for _ in 0 ..< 5 { context.beginPage() }
        }
        let session = PrintSession(items: try await PrintLoader.load([try PrintFiles.keep(data, "pdf")]))
        #expect(session.items.count == 5)
        #expect(session.size == .sheet)
        session.pages = 2 ... 4
        #expect(session.sheetCount == 3)
        #expect(session.included == [1, 2, 3])
    }

    @Test func turnsTextIntoPages() async throws {
        let file = try PrintFiles.keep(Data(String(repeating: "Hola, esto es una prueba.\n", count: 200).utf8), "txt")
        let items = try await PrintLoader.load([file])
        #expect(items.count > 1)
        #expect(!items[0].isPhoto)
    }

    @Test func leavesOutTheEmptySheets() async throws {
        let file = try PrintFiles.keep(Data("<p>Hola</p><div style='page-break-before: always'>&nbsp;</div>".utf8), "html")
        #expect(try await PrintLoader.load([file]).count == 1)
    }

    @Test func saysWhatItCannotOpen() async throws {
        await #expect(throws: PrintLoader.Failure.unsupported) { try await PrintLoader.load([try PrintFiles.keep(Data([1, 2, 3]), "zip")]) }
        await #expect(throws: PrintLoader.Failure.empty) { try await PrintLoader.load([try PrintFiles.keep(Data([1, 2, 3]), "pdf")]) }
    }

    /// The numbers a printer sends don't always have the length they should.
    @Test func readsThePrinter() throws {
        var data = Data([2, 0, 0, 0, 0, 0, 0, 1, 4])
        func add(_ tag: UInt8, _ name: String, _ value: [UInt8]) { data += [tag, 0, UInt8(name.utf8.count)] + Array(name.utf8) + [0, UInt8(value.count)] + value }
        add(0x23, "printer-state", [0, 0, 0, 3])
        add(0x22, "printer-is-accepting-jobs", [1])
        add(0x44, "printer-state-reasons", Array("media-empty-error".utf8))
        add(0x42, "marker-names", Array("Black(BK)".utf8))
        add(0x42, "", Array("MC".utf8))
        add(0x21, "marker-levels", [40])
        add(0x21, "", [0, 70])
        add(0x34, "media-col-ready", [])
        add(0x4A, "", Array("media-type".utf8))
        add(0x44, "", Array("auto".utf8))
        add(0x37, "", [])
        add(0x44, "media-ready", Array("na_letter_8.5x11in".utf8))
        data.append(3)

        let status = PrinterStatus(try #require(IPPResponse(data)))
        #expect(!status.isBusy)
        #expect(status.need == "No tiene papel. Ponle hojas.")
        #expect(status.inks == [.init(name: "Negro", level: 40)])
        #expect(status.paper == .letter)
        #expect(PrinterStatus.need(["spool-area-full-report", "marker-supply-low-warning"]) == nil)
        #expect(IPPResponse(Data([2, 0])) == nil)
        #expect(IPPResponse(data.prefix(20)) != nil)
    }
}
