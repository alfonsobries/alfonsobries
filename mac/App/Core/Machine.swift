import Foundation

/// The Mac that reaches the router. When it is this one, its own settings
/// already have the password; another Mac has to be on its list.
final class Machine {
    static let shared = Machine()

    private struct Pairing {
        let url: URL
        let password: String
    }

    private var pairing: Pairing?
    private let session: URLSession

    var isPaired: Bool { pairing != nil }

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        session = URLSession(configuration: configuration)
    }

    func pair() async {
        guard Session.shared.person?.member == .alfonso, let api = Session.shared.api else { return }
        nonisolated struct Place: Decodable, Sendable { let url: URL }
        nonisolated struct Key: Decodable, Sendable { let password: String }

        guard let place: Place = try? await api.get("machine"), Self.isTrusted(place.url) else { return }

        let own = URL.homeDirectory.appending(path: ".config/alfonsobries-companion/password")
        if let password = (try? String(contentsOf: own, encoding: .utf8))?.orNil {
            pairing = Pairing(url: place.url, password: password.trimmed)
        } else if let (data, response) = try? await session.data(from: place.url.appending(path: "companion/pair")),
                  (response as? HTTPURLResponse)?.statusCode == 200, let key = try? JSONDecoder().decode(Key.self, from: data) {
            pairing = Pairing(url: place.url, password: key.password)
        }
    }

    /// Only the private network, which encrypts plain HTTP on its own.
    private static func isTrusted(_ url: URL) -> Bool {
        #if DEBUG
        if url.host() == "127.0.0.1" { return true }
        #endif
        return url.host()?.hasSuffix(".ts.net") == true
    }

    func unpair() { pairing = nil }

    func data(_ method: String, _ path: String, query: [String: String] = [:], timeout: TimeInterval) async throws -> Data {
        guard let pairing else { throw APIError.unauthorized }
        var parts = URLComponents(url: pairing.url.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            parts.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
            // The companion reads a bare "+" as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Basic \(Data("opencode:\(pairing.password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200 ..< 300: return data
        case 401: throw APIError.unauthorized
        case 502, 503, 504: throw APIError.offline
        case let status: throw APIError.rejected(status: status, message: nil)
        }
    }
}
