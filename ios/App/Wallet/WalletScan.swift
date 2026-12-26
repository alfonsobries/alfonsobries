import PDFKit
import UIKit
import Vision

/// A scan ready to go up: one file, whatever it came from.
nonisolated struct WalletScan: Sendable {
    enum Failure: LocalizedError {
        case unreadable, tooLarge
        var errorDescription: String? {
            switch self {
            case .unreadable: "Ese archivo no se pudo abrir. Prueba con un PDF o una foto."
            case .tooLarge: "Ese archivo es demasiado grande. Prueba escaneándolo desde aquí."
            }
        }
    }

    static let limit = 10 * 1024 * 1024
    private static let longestSide: CGFloat = 2400

    let data: Data
    let type: String

    /// A PDF stays as it is unless it is too large to send.
    static func make(from data: Data) async throws -> WalletScan {
        if data.starts(with: Data("%PDF".utf8)) {
            if data.count <= limit { return WalletScan(data: data, type: "application/pdf") }
            return try await make(from: pages(of: data, limit: 20))
        }
        guard let image = UIImage(data: data) else { throw Failure.unreadable }
        return try await make(from: [image])
    }

    /// One picture stays a picture; several become one PDF.
    @concurrent static func make(from images: [UIImage]) async throws -> WalletScan {
        let pictures = images.compactMap { $0.prepared(longestSide: longestSide) }
        guard let first = pictures.first, pictures.count == images.count else { throw Failure.unreadable }
        if pictures.count == 1 { return WalletScan(data: first, type: "image/jpeg") }

        let pdf = UIGraphicsPDFRenderer(bounds: .zero).pdfData { context in
            for picture in pictures {
                guard let image = UIImage(data: picture) else { continue }
                // 200 dots per inch.
                let bounds = CGRect(x: 0, y: 0, width: image.size.width * 72 / 200, height: image.size.height * 72 / 200)
                context.beginPage(withBounds: bounds, pageInfo: [:])
                image.draw(in: bounds)
            }
        }
        guard pdf.count <= limit else { throw Failure.tooLarge }
        return WalletScan(data: pdf, type: "application/pdf")
    }

    static func pages(of data: Data, limit: Int, side: CGFloat = longestSide) -> [UIImage] {
        guard let pdf = PDFDocument(data: data) else { return [] }
        return (0 ..< min(pdf.pageCount, limit)).compactMap { index in
            guard let page = pdf.page(at: index) else { return nil }
            let size = page.bounds(for: .cropBox).size
            guard size.width > 0, size.height > 0 else { return nil }
            let scale = side / max(size.width, size.height)
            let isTurned = page.rotation % 180 != 0
            let target = CGSize(width: (isTurned ? size.height : size.width) * scale, height: (isTurned ? size.width : size.height) * scale)
            return page.thumbnail(of: target, for: .cropBox)
        }
    }

    /// The first page, for a glance.
    @concurrent static func thumbnail(of url: URL, side: CGFloat) async -> UIImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return url.pathExtension == "pdf" ? pages(of: data, limit: 1, side: side * 3).first : ImageStore.decode(data, side: side)
    }

    /// Reads the document without the scan leaving the phone.
    @concurrent func read(as kind: WalletDocument.Kind) async -> [WalletField: String] {
        let images = type == "application/pdf" ? Self.pages(of: data, limit: 4) : [UIImage(data: data)].compactMap(\.self)
        var lines: [String] = []
        for image in images {
            guard let picture = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["es-MX", "en-US"]
            try? VNImageRequestHandler(cgImage: picture, orientation: .up).perform([request])
            lines += (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return WalletReader.read(lines, as: kind)
    }
}

/// Finds a document's details in the text of its scan. Only keeps what it can
/// tell apart by its shape or its check digits: an empty field is better than a
/// wrong one.
nonisolated enum WalletReader {
    static func read(_ lines: [String], as kind: WalletDocument.Kind, today: Day = Day(.now)) -> [WalletField: String] {
        var found: [WalletField: String] = [:]
        let lines = lines.map { $0.uppercased().folding(options: .diacriticInsensitive, locale: nil) }
        let text = lines.joined(separator: "\n")
        let strips = lines.map { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "«", with: "<<").replacingOccurrences(of: "‹", with: "<") }

        if kind == .passport || kind == .visa {
            for strip in strips {
                guard let zone = machineZone(strip, today: today) else { continue }
                found[.birthDate] = zone.birth
                found[.expiresOn] = zone.expiry
                if zone.country == "MEX", kind.fields.contains(.nationality) { found[.nationality] = "Mexicana" }
                // On a visa this can be the passport's number or its own.
                if kind == .passport { found[.number] = zone.number }
            }
            if let name = strips.lazy.compactMap({ holderName($0, letter: kind == .passport ? "P" : "V") }).first { found[.name] = name }
        }

        // A certificate can print the keys of several people.
        if kind != .visa, kind != .marriage, kind != .birth || Set(text.matches(of: /\b[A-Z]{4}\d{6}[HMX][A-Z]{5}[A-Z0-9]\d\b/).map { String($0.0) }).count == 1, let curp = first(#"\b[A-Z][AEIOUX][A-Z]{2}\d{6}[HMX][A-Z]{5}[A-Z0-9]\d\b"#, in: text) {
            if kind.fields.contains(.curp) { found[.curp] = curp }
            if found[.birthDate] == nil { found[.birthDate] = birth(inCURP: curp) }
        }

        switch kind {
        case .passport: break
        case .visa:
            found[.controlNumber] = first(#"\b(?:19|20)\d{12}\b"#, in: text)
            let numbers = Set(strips.filter { $0.wholeMatch(of: /[A-Z]\d{7}|\d{8}/) != nil })
            if numbers.count == 1 { found[.number] = numbers.first }
            // The visa that is a card has a number of its own with that shape.
            let isCard = text.contains("BORDER CROSSING") || strips.contains { $0.hasPrefix("VBUSA") }
            if isCard, let name = strips.lazy.compactMap(cardName).first { found[.name] = name }
            let passports = Set(strips.filter { $0.wholeMatch(of: /[A-Z]\d{8}/) != nil })
            if passports.count == 1, !isCard { found[.passportNumber] = passports.first }
            if text.range(of: #"\bB-?1\s?/\s?B-?2\b"#, options: .regularExpression) != nil { found[.kind] = "B1/B2" }
            let named = Set(lines.compactMap { posts[$0.trimmed] })
            if named.count == 1 { found[.issuingPost] = named.first }
            found.merge(visaDates(in: text)) { $1 }
        case .ine:
            found[.electorKey] = first(#"\b[A-Z]{6}\d{8}[HMX]\d{3}\b"#, in: text)
            found[.section] = capture(#"SECCION\s*(\d{4})\b"#, in: text)
            if let year = capture(#"VIGENCIA\s*(?:\d{4}\s*-\s*)?(20\d{2})\b"#, in: text) { found[.expiresOn] = "\(year)-12-31" }
            if let strip = strips.first(where: { $0.contains("IDMEX") }), let match = strip.firstMatch(of: /IDMEX(\d{9})\d<<(\d{13})/) {
                found[.cic] = String(match.1)
                found[.ocr] = String(match.2)
            }
        case .curp:
            // The letter below the certificate is addressed to its holder.
            if let end = lines.firstIndex(where: { $0.trimmed == "PRESENTE" }), end > 0, lines[end - 1].allSatisfy({ $0.isLetter || $0 == " " }) { found[.name] = lines[end - 1].trimmed }
            let registries = Set(lines.compactMap { states[$0.trimmed] })
            if registries.count == 1 { found[.registeredIn] = registries.first }
        case .birth, .marriage: found[.electronicID] = first(#"\b\d{20}\b"#, in: text)
        case .license:
            found[.expiresOn] = labelled(#"VENC|VIGENCIA|VALIDA|EXPIRA"#, in: lines)
            found[.issuedOn] = labelled(#"EXPEDI|EMISION"#, in: lines)
        }
        return found
    }

    /// The consulates in Mexico, as a visa names them.
    private static let posts = [
        "MEXICO CITY": "Ciudad de México", "MEXICO": "Ciudad de México", "GUADALAJARA": "Guadalajara", "MONTERREY": "Monterrey", "TIJUANA": "Tijuana",
        "CIUDAD JUAREZ": "Ciudad Juárez", "HERMOSILLO": "Hermosillo", "MATAMOROS": "Matamoros", "MERIDA": "Mérida", "NOGALES": "Nogales", "NUEVO LAREDO": "Nuevo Laredo",
    ]

    /// Without the State of Mexico, which reads like the country.
    private static let states = Dictionary(uniqueKeysWithValues: [
        "Aguascalientes", "Baja California", "Baja California Sur", "Campeche", "Chiapas", "Chihuahua", "Ciudad de México", "Coahuila", "Colima", "Distrito Federal", "Durango",
        "Guanajuato", "Guerrero", "Hidalgo", "Jalisco", "Michoacán", "Morelos", "Nayarit", "Nuevo León", "Oaxaca", "Puebla", "Querétaro", "Quintana Roo", "San Luis Potosí",
        "Sinaloa", "Sonora", "Tabasco", "Tamaulipas", "Tlaxcala", "Veracruz", "Yucatán", "Zacatecas",
    ].map { ($0.uppercased().folding(options: .diacriticInsensitive, locale: nil), $0) })

    /// A visa prints three dates, like 05APR2031, and they only fit in one order.
    private static func visaDates(in text: String) -> [WalletField: String] {
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let dates = Set(text.matches(of: /\b(\d{2})\s?([A-Z]{3})\s?(\d{4})\b/).compactMap { match -> String? in
            guard let month = months.firstIndex(of: String(match.2)) else { return nil }
            return valid(String(match.3), String(format: "%02d", month + 1), String(match.1))
        }).sorted()
        return dates.count == 3 ? [.birthDate: dates[0], .issuedOn: dates[1], .expiresOn: dates[2]] : [:]
    }

    /// The second line at the foot of a passport or a visa. Every part has to
    /// match its check digit.
    static func machineZone(_ line: String, today: Day) -> (number: String, country: String, birth: String, expiry: String)? {
        let characters = Array(line)
        guard (42 ... 46).contains(characters.count) else { return nil }
        func part(_ range: Range<Int>) -> String { String(characters[range]) }
        let number = part(0 ..< 9)
        let birth = digits(part(13 ..< 19)), expiry = digits(part(21 ..< 27))
        guard check(number) == digits(part(9 ..< 10)), check(birth) == digits(part(19 ..< 20)), check(expiry) == digits(part(27 ..< 28)),
              let year = Int(birth.prefix(2)), let current = Int(today.text.dropFirst(2).prefix(2)),
              let birthDay = day(year > current ? "19" : "20", birth), let expiryDay = day("20", expiry)
        else { return nil }
        return (number.replacingOccurrences(of: "<", with: ""), part(10 ..< 13), birthDay, expiryDay)
    }

    static func check(_ text: String) -> String {
        let weights = [7, 3, 1]
        let sum = text.enumerated().reduce(0) { total, item in
            let value = item.element == "<" ? 0 : Int(String(item.element), radix: 36) ?? 0
            return total + value * weights[item.offset % 3]
        }
        return String(sum % 10)
    }

    /// Letters the reader confuses with digits, where only digits can be.
    private static func digits(_ text: String) -> String {
        let similar: [Character: Character] = ["O": "0", "Q": "0", "D": "0", "I": "1", "L": "1", "Z": "2", "S": "5", "B": "8"]
        return String(text.map { similar[$0] ?? $0 })
    }

    private static func day(_ century: String, _ text: String) -> String? {
        let parts = Array(text)
        guard parts.count == 6, parts.allSatisfy(\.isNumber) else { return nil }
        return valid("\(century)\(String(parts[0 ... 1]))", String(parts[2 ... 3]), String(parts[4 ... 5]))
    }

    private static func valid(_ year: String, _ month: String, _ day: String) -> String? {
        let text = "\(year)-\(month)-\(day)"
        return Day(Day(text).date).text == text ? text : nil
    }

    private static func holderName(_ strip: String, letter: String) -> String? {
        guard strip.count >= 38, strip.hasPrefix(letter), strip.contains("<<") else { return nil }
        let sides = strip.dropFirst(5).components(separatedBy: "<<").prefix(2).map { $0.replacingOccurrences(of: "<", with: " ").trimmed }
        guard sides.count == 2, sides.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0 == " " } }) else { return nil }
        return "\(sides[1]) \(sides[0])"
    }

    /// The last line on the back of a card: surnames, two marks and names.
    private static func cardName(_ strip: String) -> String? {
        guard (28 ... 32).contains(strip.count), strip.wholeMatch(of: /[A-Z<]+/) != nil else { return nil }
        let sides = strip.components(separatedBy: "<<").prefix(2).map { $0.replacingOccurrences(of: "<", with: " ").trimmed }
        guard sides.count == 2, sides.allSatisfy({ !$0.isEmpty }) else { return nil }
        return "\(sides[1]) \(sides[0])"
    }

    private static func birth(inCURP curp: String) -> String? {
        let characters = Array(curp)
        // A digit in this place is for those born before 2000.
        return day(characters[16].isNumber ? "19" : "20", String(characters[4 ..< 10]))
    }

    /// A date on the line that names it, or on the one below.
    private static func labelled(_ label: String, in lines: [String]) -> String? {
        for (index, line) in lines.enumerated() where line.range(of: label, options: .regularExpression) != nil {
            for candidate in [line, index + 1 < lines.count ? lines[index + 1] : ""] {
                let dates = candidate.matches(of: /\b(\d{2})[\/\-. ](\d{2})[\/\-. ](\d{4})\b/)
                if let last = dates.last, let day = valid(String(last.3), String(last.2), String(last.1)) { return day }
            }
        }
        return nil
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern), let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
