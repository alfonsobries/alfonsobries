import Foundation

/// A chat with the local model on the Mac. The conversation lives there:
/// nothing said here goes through the family API.
@Observable
final class MachineThread: ChatThread {
    private(set) var sessionID: String?
    private(set) var folder: String?
    private(set) var permissions: [MachinePermission] = []
    private(set) var isLive = false

    @ObservationIgnored private let machine: Machine
    @ObservationIgnored private var transcript = MachineTranscript()
    @ObservationIgnored private var stream: Task<Void, Never>?
    @ObservationIgnored private var lastDraft: Draft?

    init(machine: Machine, session: MachineSession? = nil) {
        self.machine = machine
        sessionID = session?.id
        folder = session?.folder
        transcript.directory = session?.location?.directory
        super.init(id: session?.id ?? UUID().uuidString, title: session?.title)
    }

    override func open() async {
        await machine.refresh()
        guard sessionID != nil else { return }
        if messages.isEmpty { phase = .loading }
        await reload()
        listen()
    }

    override func close() {
        stream?.cancel()
        stream = nil
        isLive = false
    }

    override func send(_ draft: Draft) {
        lastDraft = draft
        pinned = transcript.ask(draft.text.trimmed, pictures: draft.photos.map { .init(id: $0.id.uuidString, local: $0.data) })
        publish()
        Task { await deliver(draft) }
    }

    override func retry(_: ChatMessage) {
        guard let lastDraft else { return }
        send(lastDraft)
    }

    override func stop() {
        guard let sessionID else { return }
        Task { _ = try? await machine.data("POST", "api/session/\(sessionID)/interrupt") }
    }

    enum Decision: String { case once, always, reject }

    func answer(_ permission: MachinePermission, _ decision: Decision) {
        guard let sessionID else { return }
        transcript.removePermission(permission.id)
        publish()
        Task {
            do {
                _ = try await machine.data("POST", "api/session/\(sessionID)/permission/\(permission.id)/reply", body: ["decision": .string(decision.rawValue)])
            } catch {
                await reload()
            }
        }
    }

    private func deliver(_ draft: Draft) async {
        do {
            let id = try await session(titled: draft.text.trimmed)
            listen()
            // The answer starts right after the prompt; being connected first
            // means seeing it from the first word.
            for _ in 0 ..< 30 where !isLive { try await Task.sleep(for: .milliseconds(100)) }

            var body: [String: JSON] = ["text": .string(draft.text.trimmed)]
            if !draft.photos.isEmpty {
                body["files"] = .array(draft.photos.enumerated().map { index, photo in
                    ["uri": .string("data:image/jpeg;base64,\(photo.data.base64EncodedString())"), "name": .string("foto-\(index + 1).jpg")]
                })
            }
            _ = try await machine.data("POST", "api/session/\(id)/prompt", body: body, timeout: 60)
        } catch {
            transcript.fail(error as? APIError == .offline ? "Tu Mac no responde. Revisa que esté despierta y con Tailscale." : "La Mac no aceptó el mensaje.")
            publish()
        }
    }

    private func session(titled text: String) async throws -> String {
        if let sessionID { return sessionID }

        nonisolated struct Created: Decodable { let data: MachineSession }
        let title = text.components(separatedBy: .newlines).first?.prefix(60).description.orNil ?? "Foto"
        var permissions: [JSON] = [["action": "*", "resource": "*", "effect": .string(machine.isAutomatic ? "allow" : "ask")]]
        if !machine.isAutomatic {
            for action in ["read", "glob", "grep", "list"] { permissions.append(["action": .string(action), "resource": "*", "effect": "allow"]) }
            // Reading is free except for what holds secrets.
            permissions.append(["action": "read", "resource": "*.env*", "effect": "ask"])
        }

        var body: [String: JSON] = ["title": .string(title), "permissions": .array(permissions)]
        if let project = machine.project { body["location"] = ["directory": .string(project.path)] }
        let created = try JSONDecoder().decode(Created.self, from: await machine.data("POST", "api/session", body: body)).data
        sessionID = created.id
        folder = created.folder
        transcript.directory = created.location?.directory
        self.title = title
        return created.id
    }

    private func loadPermissions() async {
        nonisolated struct Requests: Decodable, Sendable { let data: [JSON] }
        guard let sessionID, let data = try? await machine.data("GET", "api/session/\(sessionID)/permission"),
              let requests = try? JSONDecoder().decode(Requests.self, from: data), transcript.isRunning else { return }
        transcript.setPermissions(requests.data.compactMap(MachinePermission.init))
    }

    private func reload() async {
        nonisolated struct History: Decodable, Sendable { let data: [JSON] }
        guard let sessionID else { return }

        do {
            let history = try JSONDecoder().decode(History.self, from: await machine.data("GET", "api/session/\(sessionID)/message", query: ["order": "asc", "limit": "200"]))
            transcript.load(history.data)
            await loadPermissions()
            phase = .idle
            publish()
        } catch is CancellationError {
        } catch {
            if messages.isEmpty { phase = .failed("Tu Mac no responde. Revisa que esté despierta y con Tailscale.") }
        }
    }

    private func listen() {
        guard stream == nil else { return }
        stream = Task { [weak self] in
            var isFirst = true
            while !Task.isCancelled {
                guard let self else { return }
                if let events = try? await self.machine.events() {
                    self.isLive = true
                    // Whatever happened while disconnected is in the history.
                    if !isFirst { await self.reload() }
                    isFirst = false
                    do {
                        for try await event in events where event.sessionID == self.sessionID {
                            self.transcript.apply(event)
                            self.publish()
                        }
                    } catch {}
                    self.isLive = false
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func publish() {
        if messages != transcript.messages { messages = transcript.messages }
        if permissions != transcript.permissions { permissions = transcript.permissions }
    }
}
