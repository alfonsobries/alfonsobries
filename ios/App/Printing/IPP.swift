import Foundation

/// The language printers speak: small binary messages over HTTP.
nonisolated struct IPPRequest {
    enum Operation: UInt16 { case printJob = 0x0002, validateJob = 0x0004, cancelJob = 0x0008, jobAttributes = 0x0009, printerAttributes = 0x000B }
    enum Group: UInt8 { case operation = 0x01, job = 0x02, end = 0x03 }
    enum Tag: UInt8 { case integer = 0x21, enumeration = 0x23, name = 0x42, keyword = 0x44, uri = 0x45, charset = 0x47, language = 0x48, mimeType = 0x49 }

    private(set) var data = Data()

    init(_ operation: Operation, printer: String) {
        append(UInt16(0x0200))
        append(operation.rawValue)
        append(UInt32(1))
        begin(.operation)
        add(.charset, "attributes-charset", "utf-8")
        add(.language, "attributes-natural-language", "es")
        add(.uri, "printer-uri", printer)
    }

    mutating func begin(_ group: Group) { data.append(group.rawValue) }

    mutating func add(_ tag: Tag, _ name: String, _ values: String...) {
        for (index, value) in values.enumerated() { attribute(tag.rawValue, index == 0 ? name : "", Data(value.utf8)) }
    }

    mutating func add(_ tag: Tag, _ name: String, _ value: Int) { attribute(tag.rawValue, name, Self.bytes(value)) }

    /// The sheet: its size and margins in hundredths of a millimeter.
    mutating func addMedia(width: Int, height: Int, margins: (top: Int, left: Int, bottom: Int, right: Int), type: String) {
        attribute(0x34, "media-col", Data())
        member("media-size", 0x34, Data())
        member("x-dimension", Tag.integer.rawValue, Self.bytes(width))
        member("y-dimension", Tag.integer.rawValue, Self.bytes(height))
        attribute(0x37, "", Data())
        for (name, value) in [("media-top-margin", margins.top), ("media-left-margin", margins.left), ("media-bottom-margin", margins.bottom), ("media-right-margin", margins.right)] {
            member(name, Tag.integer.rawValue, Self.bytes(value))
        }
        member("media-type", Tag.keyword.rawValue, Data(type.utf8))
        attribute(0x37, "", Data())
    }

    private mutating func member(_ name: String, _ tag: UInt8, _ value: Data) {
        attribute(0x4A, "", Data(name.utf8))
        attribute(tag, "", value)
    }

    private mutating func attribute(_ tag: UInt8, _ name: String, _ value: Data) {
        data.append(tag)
        append(UInt16(name.utf8.count))
        data.append(contentsOf: name.utf8)
        append(UInt16(value.count))
        data.append(value)
    }

    private mutating func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
    private static func bytes(_ value: Int) -> Data { withUnsafeBytes(of: Int32(value).bigEndian) { Data($0) } }
}

/// An answer, flattened: what each attribute says, by name. Values are read by
/// the length they declare, because printers don't always send the one the
/// standard asks for.
nonisolated struct IPPResponse {
    let status: UInt16
    private var values: [String: [Data]] = [:]

    var isSuccess: Bool { status < 0x0100 }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return nil }
        status = UInt16(bytes[2]) << 8 | UInt16(bytes[3])

        var index = 8, name = "", depth = 0
        func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard index + count <= bytes.count else { return nil }
            defer { index += count }
            return bytes[index ..< index + count]
        }
        func length() -> Int? { take(2).map { Int($0.first!) << 8 | Int($0.last!) } }

        while index < bytes.count {
            let tag = bytes[index]
            index += 1
            if tag == IPPRequest.Group.end.rawValue { break }
            if tag < 0x10 { depth = 0; continue }
            guard let nameLength = length(), let label = take(nameLength), let valueLength = length(), let value = take(valueLength) else { break }
            if depth == 0, !label.isEmpty { name = String(decoding: label, as: UTF8.self) }
            switch tag {
            case 0x34: depth += 1
            case 0x37: depth = max(0, depth - 1)
            default: if depth == 0 { values[name, default: []].append(Data(value)) }
            }
        }
    }

    func strings(_ name: String) -> [String] { (values[name] ?? []).map { String(decoding: $0, as: UTF8.self) } }
    func string(_ name: String) -> String? { strings(name).first }

    func ints(_ name: String) -> [Int] {
        (values[name] ?? []).compactMap { data in
            guard let first = data.first, data.count <= 8 else { return nil }
            return data.reduce(first & 0x80 == 0 ? 0 : -1) { $0 << 8 | Int($1) }
        }
    }

    func int(_ name: String) -> Int? { ints(name).first }
    func bool(_ name: String) -> Bool? { int(name).map { $0 != 0 } }
}
