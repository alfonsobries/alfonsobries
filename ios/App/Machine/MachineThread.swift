import Foundation

/// A chat with the local model on the Mac. The conversation lives there:
/// nothing said here goes through the family API.
@Observable
final class MachineThread: ChatThread {
    private(set) var sessionID: String?
    private(set) var folder: String?
    private(set) var permissions: [MachinePermission] = []
    private(set) var isLive = false
    var isSummarizing: Bool { messages.contains { $0.role == .summary && $0.isWorking } }

    @ObservationIgnored private let machine: Machine
    @ObservationIgnored private var transcript = MachineTranscript()
    @ObservationIgnored private var stream: Task<Void, Never>?
    @ObservationIgnored private var lastDraft: Draft?
    @ObservationIgnored private var preparation: Task<Prepared, Error>?
    /// What already reached the Mac, so trying again doesn't repeat it.
    @ObservationIgnored private var uploaded: [UUID: String] = [:]
    @ObservationIgnored private var notes: [URL: Machine.Note] = [:]
    @ObservationIgnored private var modelID: String?
    /// Where the page before the oldest one here starts.
    @ObservationIgnored private var olderCursor: String?
    @ObservationIgnored private var pendingPublish: Task<Void, Never>?

    init(machine: Machine, session: MachineSession? = nil) {
        self.machine = machine
        sessionID = session?.id
        folder = session?.folder
        modelID = session?.model?.id
        transcript.directory = session?.location?.directory
        super.init(id: session?.id ?? UUID().uuidString, title: session?.title)
    }

    override var acceptsFiles: Bool { true }
    override var acceptsAudio: Bool { machine.hearsNotes }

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
        pinned = transcript.ask(draft.text.trimmed, pictures: draft.photos.map { .init(id: $0.id.uuidString, local: $0.data) }, files: draft.files.map { .init(path: $0.name) },
                                audio: draft.recording.map { .init(url: $0.url, duration: $0.duration) })
        publish()
        Task { await deliver(draft) }
    }

    override func retry(_: ChatMessage) {
        guard let lastDraft else { return }
        send(lastDraft)
    }

    override func stop() {
        if let preparation { return preparation.cancel() }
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
            let task = Task {
                // Both take a moment, and neither needs the other.
                async let awake: Void = wakeModel()
                let said = try await words(of: draft)
                try await awake
                return Prepared(said: said, paths: try await upload(draft))
            }
            preparation = task
            defer { preparation = nil }
            let ready = try await task.value
            preparation = nil
            let question = MachineFiles.question(ready.said, sent: ready.paths)
            transcript.sent(question)
            publish()
            let id = try await session(titled: ready.said.orNil ?? draft.files.first?.name ?? "")
            try await followModel(id)
            listen()
            // The answer starts right after the prompt; being connected first
            // means seeing it from the first word.
            for _ in 0 ..< 30 where !isLive { try await Task.sleep(for: .milliseconds(100)) }

            var body: [String: JSON] = ["text": .string(question)]
            // A model that can't see gets them as files only.
            if !draft.photos.isEmpty, machine.currentModel?.vision != false {
                body["files"] = .array(draft.photos.enumerated().map { index, photo in
                    ["uri": .string("data:image/jpeg;base64,\(photo.data.base64EncodedString())"), "name": .string("foto-\(index + 1).jpg")]
                })
            }
            _ = try await machine.data("POST", "api/session/\(id)/prompt", body: body, timeout: 60)
        } catch is CancellationError {
            transcript.fail("No se mandó a la Mac.")
            publish()
        } catch is Unheard {
            transcript.fail("Tu Mac no oyó que dijeras algo. Graba la nota otra vez.")
            publish()
        } catch is NotWritten {
            transcript.fail("Tu Mac no pudo escuchar tu nota. Intenta otra vez.")
            publish()
        } catch is ModelOff {
            transcript.fail("El modelo de tu Mac no prendió.")
            publish()
        } catch APIError.rejected(status: 413, message: _) {
            transcript.fail("El archivo es demasiado grande para mandarlo a la Mac.")
            publish()
        } catch {
            transcript.fail(error as? APIError == .offline ? "Tu Mac no responde. Revisa que esté despierta y con Tailscale." : "La Mac no aceptó el mensaje.")
            publish()
        }
    }

    private struct Prepared { let said: String; let paths: [String] }
    private struct ModelOff: Error {}
    private struct Unheard: Error {}
    private struct NotWritten: Error {}

    /// What the person wrote, or what the Mac heard in their voice note.
    private func words(of draft: Draft) async throws -> String {
        guard let recording = draft.recording else { return draft.text.trimmed }
        if machine.model == .on { working(on: "voice") }
        let note: Machine.Note
        if let known = notes[recording.url] {
            note = known
        } else {
            let name = "Nota \(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.space))).m4a"
            do {
                note = try await machine.write(down: recording.url, name: name)
            } catch let APIError.rejected(status, _) where status != 413 {
                throw NotWritten()
            }
        }
        guard let path = note.path, !note.text.isEmpty else { throw Unheard() }
        notes[recording.url] = note
        transcript.heard(note.text)
        publish()
        return MachineFiles.question(said: note.text, in: path, seconds: recording.duration)
    }

    /// A chat answers with whichever model the Mac has on, also one started before the switch.
    private func followModel(_ id: String) async throws {
        guard let running = machine.runningModel, running != modelID else { return }
        _ = try await machine.data("POST", "api/session/\(id)/model", body: ["model": ["id": .string(running), "providerID": "local"]])
        modelID = running
    }

    /// Writing is enough to turn the model on.
    private func wakeModel() async throws {
        await machine.refresh()
        guard machine.reach == .connected else { throw APIError.offline }
        guard machine.model != .on else { return }

        working(on: "model")
        if machine.model == .off { await machine.switchModel(on: true) }
        for _ in 0 ..< 180 where machine.isSwitching || machine.model == .starting {
            try await Task.sleep(for: .seconds(1))
            if !machine.isSwitching { await machine.refresh() }
        }
        try Task.checkCancellation()
        machine.problem = nil
        guard machine.model == .on else { throw ModelOff() }
    }

    private func working(on activity: String) {
        transcript.working(on: activity)
        publish()
    }

    private func upload(_ draft: Draft) async throws -> [String] {
        if !draft.files.isEmpty || !draft.photos.isEmpty { working(on: "upload") }
        var paths: [String] = []
        for file in draft.files {
            paths.append(try await upload(file.id, file.url, name: file.name))
        }
        // Seeing a photo and having it as a file are two different things.
        for (index, photo) in draft.photos.enumerated() {
            let copy = URL.temporaryDirectory.appending(path: "\(photo.id).jpg")
            try photo.data.write(to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            paths.append(try await upload(photo.id, copy, name: "foto-\(index + 1).jpg"))
        }
        try Task.checkCancellation()
        return paths
    }

    private func upload(_ id: UUID, _ file: URL, name: String) async throws -> String {
        if let path = uploaded[id] { return path }
        let path = try await machine.upload(file, name: name)
        uploaded[id] = path
        return path
    }

    private func session(titled text: String) async throws -> String {
        if let sessionID { return sessionID }

        nonisolated struct Created: Decodable { let data: MachineSession }
        let title = text.components(separatedBy: .newlines).first?.prefix(60).description.orNil ?? "Foto"
        var permissions: [JSON] = [["action": "*", "resource": "*", "effect": .string(machine.isAutomatic ? "allow" : "ask")]]
        if !machine.isAutomatic {
            for action in ["read", "glob", "grep", "list"] { permissions.append(["action": .string(action), "resource": "*", "effect": "allow"]) }
            // What the phone sent was already meant for it.
            if let inbox = machine.inbox { permissions.append(["action": "external_directory", "resource": .string(inbox + "/*"), "effect": "allow"]) }
            // Reading is free except for what holds secrets.
            permissions.append(["action": "read", "resource": "*.env*", "effect": "ask"])
        }

        var body: [String: JSON] = ["title": .string(title), "permissions": .array(permissions)]
        if let project = machine.project { body["location"] = ["directory": .string(project.path)] }
        if let running = machine.runningModel {
            body["model"] = ["id": .string(running), "providerID": "local"]
            modelID = running
        }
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

    private nonisolated struct Page: Decodable, Sendable {
        struct Cursor: Decodable, Sendable { let next: String? }
        let data: [JSON]
        let cursor: Cursor?
    }

    /// Newest first. Every step of an answer counts, so it's a few turns.
    private func page(_ cursor: String? = nil) async throws -> Page {
        guard let sessionID else { throw CancellationError() }
        let place = cursor.map { ["cursor": $0] } ?? ["order": "desc"]
        let query = place.merging(["limit": "60"]) { $1 }
        return try await Self.decode(await machine.data("GET", "api/session/\(sessionID)/message", query: query))
    }

    @concurrent private nonisolated static func decode(_ data: Data) async throws -> Page {
        try JSONDecoder().decode(Page.self, from: data)
    }

    override func loadOlder() async {
        guard !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }

        // A page can be all steps of one answer and add nothing to scroll to.
        let shown = transcript.messages.count
        while let cursor = olderCursor, transcript.messages.count == shown {
            guard let older = try? await page(cursor), cursor == olderCursor else { return }
            transcript.load(older: older.data.reversed())
            follow(older)
        }
        publish()
    }

    private func follow(_ page: Page) {
        olderCursor = page.data.isEmpty ? nil : page.cursor?.next
        hasOlder = olderCursor != nil
    }

    /// Condenses the conversation so far, so the model has room to go on.
    func summarize() {
        guard let sessionID, !isResponding, !isSummarizing else { return }
        transcript.beginSummary()
        publish()
        Task {
            do {
                await machine.refresh()
                guard machine.reach == .connected else { throw APIError.offline }
                if machine.model != .on { await machine.switchModel(on: true) }
                guard machine.model == .on else { throw ModelOff() }
                try await followModel(sessionID)
                listen()
                for _ in 0 ..< 30 where !isLive { try await Task.sleep(for: .milliseconds(100)) }
                _ = try await machine.data("POST", "api/session/\(sessionID)/compact", body: [:])
            } catch {
                transcript.endSummary(nil)
                publish()
                let isOffline = error as? APIError == .offline
                machine.problem = machine.problem ?? (isOffline ? "Tu Mac no responde. Revisa que esté despierta y con Tailscale." : "No se pudo resumir el chat.")
            }
        }
    }

    private func reload() async {
        // A question still on its way isn't in the history.
        guard sessionID != nil, preparation == nil else { return }

        do {
            let newest = try await page()
            if !transcript.load(newest: newest.data.reversed()) { follow(newest) }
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
                if let events = try? await self.machine.events(of: self.sessionID) {
                    self.isLive = true
                    // Whatever happened while disconnected is in the history.
                    if !isFirst { await self.reload() }
                    isFirst = false
                    do {
                        for try await event in events {
                            self.transcript.apply(event)
                            self.publishSoon(event)
                        }
                    } catch {}
                    self.isLive = false
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Words arrive faster than anyone reads, and drawing each one means going
    /// through the whole answer again.
    private func publishSoon(_ event: MachineEvent) {
        guard event.type.hasSuffix(".delta") else { return publish() }
        guard pendingPublish == nil else { return }
        pendingPublish = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            self?.publish()
        }
    }

    private func publish() {
        pendingPublish = nil
        if messages != transcript.messages { messages = transcript.messages }
        if permissions != transcript.permissions { permissions = transcript.permissions }
    }
}
