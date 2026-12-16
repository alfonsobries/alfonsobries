import UIKit

/// Puts a file where the API can pick it up: the API signs an address, the
/// phone uploads straight to storage, and the request that uses the file names
/// its key.
nonisolated enum Upload {
    private struct Ticket: Decodable, Sendable {
        let url: URL
        let key: String
    }

    static func image(_ data: Data, png: Bool = false, with api: API) async throws -> String {
        try await file(data, type: png ? "image/png" : "image/jpeg", extension: png ? "png" : "jpg", with: api)
    }

    static func audio(_ url: URL, with api: API) async throws -> String {
        try await file(try Data(contentsOf: url), type: "audio/m4a", extension: "m4a", with: api)
    }

    private static func file(_ data: Data, type: String, extension ext: String, with api: API) async throws -> String {
        let raw = try await api.data("POST", "temp-files/presign", body: ["content_type": .string(type), "extension": .string(ext)])
        let ticket = try API.decode(Ticket.self, from: raw)

        var request = URLRequest(url: ticket.url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 120
        request.setValue(type, forHTTPHeaderField: "Content-Type")

        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.upload(for: request, from: data)
        } catch is URLError {
            throw APIError.offline
        }

        guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
            throw APIError.rejected(status: 0, message: "No se pudo subir el archivo. Intenta de nuevo.")
        }

        return ticket.key
    }
}

nonisolated extension UIImage {
    /// A photo small enough to send on a phone connection and large enough for
    /// a receipt to stay readable.
    func prepared(longestSide: CGFloat = 1800, quality: CGFloat = 0.82) -> Data? {
        let scale = min(1, longestSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: quality) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
