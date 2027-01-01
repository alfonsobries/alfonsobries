import Foundation

nonisolated struct MachineSession: Codable, Identifiable, Equatable, Sendable {
    struct Time: Codable, Equatable, Sendable { let created: Double; let updated: Double }
    struct Location: Codable, Equatable, Sendable { let directory: String }
    struct ModelRef: Codable, Equatable, Sendable { let id: String; let providerID: String }

    let id: String
    var title: String?
    let time: Time
    let location: Location?
    let model: ModelRef?

    var updated: Date { Date(timeIntervalSince1970: time.updated / 1000) }
    var folder: String? { location.map { URL(filePath: $0.directory).lastPathComponent } }
}

/// Alfonso's Mac: the companion that turns the local model on and off, and the
/// OpenCode server that chats and runs commands. Both are only reachable over
/// the private network, with the password the pairing code carried.
@Observable
final class Machine {
    static let shared = Machine()

    nonisolated struct Pairing: Codable, Equatable, Sendable {
        static let vaultKey = "machine-pairing"
        let url: URL
        let password: String
        let name: String

        /// Only the private network, which encrypts plain HTTP on its own.
        static func isTrusted(_ url: URL) -> Bool {
            guard let host = url.host(), url.scheme == "http" || url.scheme == "https" else { return false }
            #if DEBUG
            if host == "127.0.0.1" { return true }
            #endif
            return host.hasSuffix(".ts.net")
        }
    }

    enum Reach: Equatable { case unknown, unreachable, rejected, connected }
    enum Model: String, Decodable, Sendable { case off, starting, on }

    nonisolated struct Project: Decodable, Identifiable, Hashable, Sendable {
        enum Kind: String, Decodable, Sendable { case workspace, project, home }
        let path: String
        let name: String
        let kind: Kind?
        var id: String { path }
    }

    /// One of the models `ai` can run. Only one is on at a time.
    nonisolated struct LocalModel: Decodable, Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let detail: String
        /// Gigabytes of memory it takes while on.
        let memory: Int
        /// Whether it sees pictures; one that doesn't gets them as files.
        let vision: Bool?
        let size: Int64
        let downloaded: Int64
        let installed: Bool
        let downloading: Bool

        var progress: Double { size > 0 ? min(1, Double(downloaded) / Double(size)) : 0 }
    }

    private nonisolated struct Models: Decodable, Sendable {
        let `default`: String
        let running: String?
        let models: [LocalModel]
    }

    private(set) var pairing: Pairing?
    private(set) var reach: Reach = .unknown
    private(set) var model: Model = .off
    private(set) var projects: [Project] = []
    private(set) var models: [LocalModel] = []
    /// The one the Mac turns on when asked, as with `ai use`.
    private(set) var defaultModel: String?
    private(set) var runningModel: String?
    /// Where the Mac keeps what the phone sends.
    private(set) var inbox: String?
    private(set) var maxUpload: Int?
    /// Whether the Mac has what it takes to write down a voice note.
    private(set) var hearsNotes = false
    private(set) var sessions: [MachineSession] = []
    private(set) var isSwitching = false
    var problem: String?
    /// Which folder new chats work in, and whether they ask before acting.
    var project: Project? { didSet { UserDefaults.standard.set(project?.path, forKey: "machine.project") } }
    var isAutomatic = false

    /// Only Alfonso's account sees the Mac: for anyone else it doesn't exist,
    /// even with a pairing left in the keychain.
    var isPaired: Bool { pairing != nil && Session.shared.person?.member == .alfonso }
    /// The one that answers: the model that is on, or the one that will be.
    var currentModel: LocalModel? { models.first { $0.id == (runningModel ?? defaultModel) } }

    @ObservationIgnored private let urlSession: URLSession

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        urlSession = URLSession(configuration: configuration)
        let saved = Vault.get(Pairing.vaultKey)
        pairing = saved.flatMap { try? JSONDecoder().decode(Pairing.self, from: Data($0.utf8)) }
        // Writing it again moves it to the keychain the widgets share.
        if let saved { Vault.set(saved, for: Pairing.vaultKey) }
        #if DEBUG
        if let link = ProcessInfo.processInfo.environment["MACHINE_LINK"].flatMap(URL.init(string:)), let url = URL(string: "/", relativeTo: link)?.absoluteURL, let password = link.password() {
            pairing = Pairing(url: url, password: password, name: "Mac de prueba")
        }
        #endif
    }

    /// The family API knows where the Mac is, and the Mac gives its password to
    /// the phones it knows. Nothing to scan or type.
    func pair() async {
        guard Session.shared.person?.member == .alfonso, let api = Session.shared.api else { return }
        nonisolated struct Place: Decodable, Sendable { let url: URL }
        nonisolated struct Key: Decodable, Sendable { let name: String; let password: String }

        do {
            let place: Place = try await api.get("machine")
            guard Pairing.isTrusted(place.url) else { return }
            let (data, response) = try await urlSession.data(from: place.url.appending(path: "companion/pair"))
            try Self.check(response)
            let key = try JSONDecoder().decode(Key.self, from: data)
            let pairing = Pairing(url: place.url, password: key.password, name: key.name)
            self.pairing = pairing
            Vault.set((try? JSONEncoder().encode(pairing)).map { String(decoding: $0, as: UTF8.self) }, for: Pairing.vaultKey)
        } catch is CancellationError {
        } catch APIError.rejected(status: 403, message: _) {
            reach = .rejected
        } catch {
            reach = .unreachable
        }
    }

    func unpair() {
        Vault.set(nil, for: Pairing.vaultKey)
        pairing = nil
        reach = .unknown
        sessions = []
        projects = []
        project = nil
        models = []
        defaultModel = nil
        runningModel = nil
    }

    private nonisolated struct Status: Decodable, Sendable { let model: Model; let models: Models?; let projects: [Project]; let inbox: String?; let maxUpload: Int?; let voice: Bool? }

    func refresh(renewing: Bool = true) async {
        if !isPaired { await pair() }
        guard isPaired else { return }
        do {
            let status = try JSONDecoder().decode(Status.self, from: await data("GET", "companion/status"))
            reach = .connected
            model = status.model
            projects = status.projects
            inbox = status.inbox
            maxUpload = status.maxUpload
            hearsNotes = status.voice ?? false
            if let listed = status.models {
                models = listed.models
                defaultModel = listed.default
                runningModel = listed.running
            }
            if project == nil || !projects.contains(project!) {
                let saved = UserDefaults.standard.string(forKey: "machine.project")
                project = projects.first { $0.path == saved } ?? projects.first
            }
        } catch APIError.unauthorized where renewing {
            await pair()
            if reach != .rejected { await refresh(renewing: false) }
        } catch APIError.unauthorized {
            reach = .rejected
        } catch is CancellationError {
        } catch {
            reach = .unreachable
        }
    }

    func switchModel(on: Bool) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        problem = nil
        if on { model = .starting }

        do {
            _ = try await data("POST", "companion/model/\(on ? "start" : "stop")", timeout: 200)
            await refresh()
        } catch APIError.rejected(status: 423, message: _) {
            problem = "Lo estás usando en una ventana de la Mac. Ciérrala y se apaga solo."
        } catch APIError.rejected(status: 404, message: _) {
            await refresh()
            problem = "\(currentModel?.name ?? "El modelo") no está bajado en la Mac. Bájalo en Modelos."
        } catch is CancellationError {
            await Task { await refresh() }.value
        } catch {
            await refresh()
            problem = reach == .connected ? (on ? "El modelo no arrancó. Revisa `ai log` en la Mac." : "No se pudo apagar el modelo.") : "Tu Mac dejó de responder."
        }
    }

    /// Makes it the one the Mac uses, and swaps it in if another is on.
    func use(_ chosen: LocalModel) async {
        guard !isSwitching, chosen.id != defaultModel || (runningModel != nil && runningModel != chosen.id) else { return }
        isSwitching = true
        defer { isSwitching = false }
        problem = nil
        let wasOn = model != .off
        defaultModel = chosen.id
        if wasOn { model = .starting }

        do {
            _ = try await data("POST", "companion/model/use", query: ["name": chosen.id], timeout: 270)
        } catch APIError.rejected(status: 423, message: _) {
            problem = "Tu Mac está usando el modelo en una ventana de ai code. Ciérrala y vuelve a intentar."
        } catch APIError.rejected(status: 404, message: _) {
            problem = "\(chosen.name) todavía no está bajado."
        } catch is CancellationError {
        } catch {
            problem = wasOn ? "\(chosen.name) no arrancó. Revisa `ai log` en la Mac." : "No se pudo cambiar el modelo."
        }
        await Task { await refresh() }.value
    }

    func download(_ chosen: LocalModel) async {
        problem = nil
        do {
            _ = try await data("POST", "companion/models/pull", query: ["name": chosen.id])
        } catch is CancellationError {
        } catch {
            problem = "No se pudo empezar a bajar \(chosen.name). Revisa el espacio libre en la Mac."
        }
        await refresh()
    }

    /// Frees its space; it can always be downloaded again.
    func remove(_ chosen: LocalModel) async {
        problem = nil
        do {
            _ = try await data("POST", "companion/models/remove", query: ["name": chosen.id], timeout: 60)
        } catch APIError.rejected(status: 423, message: _) {
            problem = "\(chosen.name) está prendido. Apágalo o usa otro antes de borrarlo."
        } catch is CancellationError {
        } catch {
            problem = "No se pudo borrar \(chosen.name)."
        }
        await refresh()
    }

    /// A new folder in the Mac's workspace, chosen for new chats.
    func makeFolder(named name: String) async {
        problem = nil
        do {
            let made = try JSONDecoder().decode(Project.self, from: await data("POST", "companion/folders", query: ["name": name]))
            await refresh()
            project = projects.first { $0.path == made.path } ?? made
        } catch APIError.rejected(status: 422, message: _) {
            problem = "Ese nombre no sirve para una carpeta. Usa otro sin / ni punto al inicio."
        } catch is CancellationError {
        } catch {
            problem = "No se pudo crear la carpeta."
        }
    }

    private nonisolated struct SessionPage: Decodable, Sendable {
        struct Cursor: Decodable, Sendable { let next: String? }
        let data: [MachineSession]
        let cursor: Cursor?
    }

    @ObservationIgnored private var sessionSearch = ""
    /// Where the older chats start, while there are more.
    private(set) var olderSessions: String?

    func refreshSessions(search: String = "") async {
        guard let page = try? await sessionPage(["search": search]), !Task.isCancelled else { return }
        sessionSearch = search
        sessions = page.data
        olderSessions = page.cursor?.next
    }

    func loadOlderSessions() async {
        guard let cursor = olderSessions, let page = try? await sessionPage(["search": sessionSearch, "cursor": cursor]), cursor == olderSessions else { return }
        let known = Set(sessions.map(\.id))
        sessions += page.data.filter { !known.contains($0.id) }
        olderSessions = page.data.isEmpty ? nil : page.cursor?.next
    }

    private func sessionPage(_ query: [String: String]) async throws -> SessionPage {
        // "null" leaves out the ones a chat opens for its own helpers.
        var query = query.filter { !$0.value.isEmpty }
        query["limit"] = "40"
        query["parentID"] = "null"
        if query["cursor"] == nil { query["order"] = "desc" }
        return try JSONDecoder().decode(SessionPage.self, from: await data("GET", "api/session", query: query))
    }

    func rename(_ session: MachineSession, to title: String) async throws {
        _ = try await data("PATCH", "api/session/\(session.id)", body: ["title": .string(title)])
        if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index].title = title }
    }

    func delete(_ session: MachineSession) async throws {
        _ = try await data("DELETE", "api/session/\(session.id)")
        sessions.removeAll { $0.id == session.id }
    }

    func data(_ method: String, _ path: String, query: [String: String] = [:], body: [String: JSON]? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        let request = try request(method, path, query: query, body: body, timeout: timeout)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }

        try Self.check(response)
        return data
    }

    /// Saves a file on the Mac and says where it ended up.
    func upload(_ file: URL, name: String) async throws -> String {
        nonisolated struct Saved: Decodable { let path: String }
        return try JSONDecoder().decode(Saved.self, from: await send(file, to: "companion/files", name: name, timeout: 60)).path
    }

    /// What a voice note says and where the Mac kept it; no text and no place
    /// when nobody speaks in it.
    nonisolated struct Note: Decodable, Equatable, Sendable { let path: String?; let text: String }

    func write(down recording: URL, name: String) async throws -> Note {
        try JSONDecoder().decode(Note.self, from: await send(recording, to: "companion/voice", name: name, timeout: 180))
    }

    private func send(_ file: URL, to path: String, name: String, timeout: TimeInterval) async throws -> Data {
        // Refused here because the Mac hangs up on one this big, which looks
        // like a lost connection.
        if let maxUpload, let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxUpload {
            throw APIError.rejected(status: 413, message: nil)
        }
        var request = try request("POST", path, query: ["name": name], timeout: timeout)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.upload(for: request, fromFile: file)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }
        try Self.check(response)
        return data
    }

    /// Brings a file over, under its own name so it opens and shares as such.
    func download(_ path: String) async throws -> URL {
        let request = try request("GET", "companion/file", query: ["path": path], timeout: 60)
        let (temporary, response): (URL, URLResponse)
        do {
            (temporary, response) = try await urlSession.download(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }
        try Self.check(response)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let target = folder.appending(path: URL(filePath: path).lastPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    private static func check(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200 ..< 300: return
        case 401: throw APIError.unauthorized
        case 502, 503, 504: throw APIError.offline
        case let status: throw APIError.rejected(status: status, message: nil)
        }
    }

    /// Everything the server reports, as it happens.
    func events(of session: String?) async throws -> AsyncThrowingStream<MachineEvent, Error> {
        var request = try request("GET", "api/event", timeout: 90)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await urlSession.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.offline }

        return AsyncThrowingStream { continuation in
            let task = Task.detached {
                do {
                    for try await line in bytes.lines {
                        if let event = MachineEvent(line: line), event.sessionID == session { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: [String: JSON]? = nil, timeout: TimeInterval? = nil) throws -> URLRequest {
        guard isPaired, let pairing else { throw APIError.unauthorized }
        var url = pairing.url.appending(path: path)
        if !query.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
            // The companion reads a bare "+" as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            url = parts.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        let credentials = Data("opencode:\(pairing.password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }
}
