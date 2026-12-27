import Foundation
import OSLog

nonisolated enum APIError: LocalizedError, Equatable {
    case offline
    case unauthorized
    case rejected(status: Int, message: String?)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .offline: "No hay conexión. Intenta de nuevo cuando vuelva."
        case .unauthorized: "Tu sesión terminó. Vuelve a entrar."
        case let .rejected(_, message): message ?? "Algo salió mal. Intenta de nuevo en un momento."
        case .unreadable: "La respuesta llegó incompleta. Intenta de nuevo."
        }
    }

    var isOffline: Bool { self == .offline }
}

/// The family API. Every request carries the session's token; a rejected token
/// ends the session wherever it happens.
nonisolated final class API: Sendable {
    /// Tells the API what this version can read.
    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    let baseURL: URL
    let token: String
    private let onUnauthorized: @Sendable () -> Void
    private let session: URLSession

    init(baseURL: URL = Config.apiURL, token: String, session: URLSession? = nil, onUnauthorized: @escaping @Sendable () -> Void = {}) {
        self.baseURL = baseURL
        self.token = token
        self.onUnauthorized = onUnauthorized

        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 25
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    struct Envelope<Value: Decodable & Sendable>: Decodable, Sendable { let data: Value }
    struct Nothing: Decodable, Sendable { init(from _: Decoder) {} }

    func get<Value: Decodable & Sendable>(_ path: String, _ query: [String: String?] = [:]) async throws -> Value {
        try Self.decode(Envelope<Value>.self, from: await data("GET", path, query: query)).data
    }

    func send<Value: Decodable & Sendable>(_ method: String, _ path: String, _ body: [String: JSON] = [:]) async throws -> Value {
        try Self.decode(Envelope<Value>.self, from: await data(method, path, body: body)).data
    }

    func perform(_ method: String, _ path: String, _ body: [String: JSON] = [:], timeout: TimeInterval? = nil) async throws {
        _ = try await data(method, path, body: body, timeout: timeout)
    }

    func data(_ method: String, _ path: String, query: [String: String?] = [:], body: [String: JSON]? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        let items = query.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
        if !items.isEmpty {
            components.queryItems = items.sorted { $0.name < $1.name }
            // The server reads a bare "+" as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("es", forHTTPHeaderField: "Accept-Language")
        request.setValue(Self.build, forHTTPHeaderField: "X-App-Build")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        if let body, method != "GET" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        return try await run(request)
    }

    /// Sends a file through the API itself, for what must never sit unencrypted in storage.
    func upload<Value: Decodable & Sendable>(_ path: String, file: Data, type: String, named name: String, fields: [String: String] = [:]) async throws -> Value {
        let boundary = "file-\(UUID().uuidString)"
        var body = Data()
        for (key, value) in fields { body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8)) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("es", forHTTPHeaderField: "Accept-Language")
        request.setValue(Self.build, forHTTPHeaderField: "X-App-Build")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try Self.decode(Envelope<Value>.self, from: await run(request)).data
    }

    func run(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)

        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw APIError.offline
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        switch status {
        case 200 ..< 300:
            return data
        case 401:
            onUnauthorized()
            throw APIError.unauthorized
        default:
            // A 500's message is written for developers.
            let message = status < 500 || status == 503 ? Self.message(in: data) : nil
            throw APIError.rejected(status: status, message: message)
        }
    }

    static func message(in data: Data) -> String? {
        struct Failure: Decodable { let message: String? }
        return (try? JSONDecoder().decode(Failure.self, from: data))?.message
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            Logger(subsystem: "com.alfonsobries.app", category: "api").fault("\(String(describing: type)): \(String(describing: error))")
            throw APIError.unreadable
        }
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)

            if let date = Date(iso: text) {
                return date
            }

            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
        }
        return decoder
    }
}

/// A JSON value for request bodies, written as plain literals.
nonisolated enum JSON: Codable, Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case string(String), int(Int), double(Double), bool(Bool), null, array([JSON]), object([String: JSON])

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(floatLiteral value: Double) { self = .double(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(nilLiteral _: ()) { self = .null }
    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements) { $1 }) }

    init(_ value: String?) { self = value.map(JSON.string) ?? .null }
    init(_ value: Int?) { self = value.map(JSON.int) ?? .null }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Every wrong guess throws, which is slow, so the usual ones go first.
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: JSON].self) { self = .object(value) }
        else if let value = try? container.decode([JSON].self) { self = .array(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else { self = .bool(try container.decode(Bool.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .double(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    subscript(key: String) -> JSON? {
        if case let .object(value) = self { value[key] } else { nil }
    }

    var text: String? {
        if case let .string(value) = self { value } else { nil }
    }
}

nonisolated extension Date {
    init?(iso text: String) {
        if let date = try? Date(text, strategy: .iso8601) {
            self = date
        } else if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            self = date
        } else {
            return nil
        }
    }

    var iso: String { formatted(.iso8601) }
}
