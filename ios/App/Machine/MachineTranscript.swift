import Foundation

nonisolated struct MachineEvent: Decodable, Sendable {
    let type: String
    let data: JSON

    init?(line: String) {
        guard line.hasPrefix("data:"), let event = try? JSONDecoder().decode(MachineEvent.self, from: Data(line.dropFirst(5).utf8)) else { return nil }
        self = event
    }

    subscript(key: String) -> String? { data[key]?.text }
    var sessionID: String? { self["sessionID"] }
}

/// Something the Mac wants to do and waits for an answer about.
nonisolated struct MachinePermission: Identifiable, Equatable, Sendable {
    let id: String
    let action: String
    let resources: [String]
    /// For edits, the lines that go and the lines that come.
    let changes: [String]

    init?(_ data: JSON) {
        guard let id = data["id"]?.text, let action = data["action"]?.text else { return nil }
        self.id = id
        self.action = action
        if case let .array(items) = data["resources"] { resources = items.compactMap(\.text) } else { resources = [] }
        if case let .array(files) = data["metadata"]?["files"] {
            changes = files.flatMap { ($0["patch"]?.text ?? "").components(separatedBy: "\n") }
                .filter { ($0.hasPrefix("+") && !$0.hasPrefix("+++")) || ($0.hasPrefix("-") && !$0.hasPrefix("---")) }
        } else {
            changes = []
        }
    }
}

/// Builds the conversation out of what OpenCode says. Several of its messages
/// in a row (think, run, write) are one answer here.
nonisolated struct MachineTranscript: Sendable {
    private(set) var messages: [ChatMessage] = []
    private(set) var permissions: [MachinePermission] = []
    private(set) var isRunning = false
    /// Where the Mac works, so paths inside of it read short.
    var directory: String?
    /// The server's entries behind `messages`, oldest first.
    private var history: [JSON] = []
    /// Longer than what a row shows, and there can be hundreds of them.
    private static let longestOutput = 6001
    /// Where each streamed block landed: message, kind and position.
    private var slots: [String: Int] = [:]

    mutating func ask(_ text: String, pictures: [ChatMessage.Picture], files: [ChatMessage.File] = [], audio: ChatMessage.Audio? = nil) -> String {
        let id = UUID().uuidString
        var question = ChatMessage(id: id, role: .user, pictures: pictures)
        question.text = text
        question.files = files.isEmpty ? nil : files
        question.audio = audio
        messages.append(question)
        slots = [:]
        messages.append(ChatMessage(id: "answer-\(id)", role: .assistant, status: .pending))
        isRunning = true
        return id
    }

    mutating func working(on activity: String) {
        guard messages.last?.role == .assistant else { return }
        messages[messages.count - 1].activity = activity
    }

    /// Shown as soon as it is written, before the model has it.
    mutating func heard(_ text: String) {
        guard let index = messages.lastIndex(where: { $0.role == .user }) else { return }
        messages[index].audio?.transcript = text
    }

    /// The files now have a place on the Mac, where their cards open them from.
    mutating func sent(_ question: String) {
        guard let index = messages.lastIndex(where: { $0.role == .user }) else { return }
        messages[index] = Self.question(messages[index], question)
        messages[messages.count - 1].activity = nil
    }

    /// A photo is already on screen, so its file isn't listed.
    private static func question(_ message: ChatMessage, _ text: String) -> ChatMessage {
        var message = message
        let (rest, files) = MachineFiles.read(question: text)
        let (written, note) = MachineFiles.readNote(rest)
        if var note {
            note.url = message.audio?.url
            message.audio = note
            message.text = ""
        } else {
            message.text = written
        }
        let listed = files.dropLast(min(files.count, message.pictures.count))
        message.files = listed.isEmpty ? nil : Array(listed)
        return message
    }

    /// Cards for the files an answer links.
    private func withFiles(_ answer: ChatMessage) -> ChatMessage {
        var answer = answer
        var files = answer.files ?? []
        for (position, part) in answer.parts.enumerated() {
            guard case let .text(text) = part else { continue }
            let (clean, linked) = MachineFiles.read(answer: text, directory: directory)
            if linked.isEmpty { continue }
            answer.parts[position] = .text(clean)
            files += linked.filter { !files.contains($0) }
        }
        answer.files = files.isEmpty ? nil : files
        return answer
    }

    mutating func fail(_ message: String) {
        isRunning = false
        permissions = []
        finish(.failed, error: message)
    }

    mutating func removePermission(_ id: String) { permissions.removeAll { $0.id == id } }
    mutating func setPermissions(_ list: [MachinePermission]) { permissions = list }

    /// Puts the newest page in place, after the older ones already here. False
    /// when it doesn't reach them, so they were dropped.
    @discardableResult
    mutating func load(newest page: [JSON]) -> Bool {
        let fresh = Set(page.compactMap { $0["id"]?.text })
        let overlap = history.firstIndex { fresh.contains($0["id"]?.text ?? "") }
        if let overlap {
            history = history[..<overlap] + page
        } else {
            if !history.isEmpty { messages = [] }
            history = page
        }

        var rebuilt = build(history)
        // Keep identities, so the screen doesn't jump when it reconciles.
        for index in rebuilt.indices where index < messages.count && messages[index].role == rebuilt[index].role {
            rebuilt[index].id = messages[index].id
            if rebuilt[index].pictures.isEmpty { rebuilt[index].pictures = messages[index].pictures }
            rebuilt[index].audio?.url = messages[index].audio?.url
        }

        // A summary between two steps of an answer doesn't end it.
        let step = history.last { $0["type"]?.text != "compaction" }?["type"]?.text
        isRunning = step == "user" || step == "assistant"
        if isRunning {
            if rebuilt.last?.role != .assistant { rebuilt.append(ChatMessage(id: "answer-\(UUID().uuidString)", role: .assistant)) }
            rebuilt[rebuilt.count - 1].status = .pending
        }
        messages = rebuilt
        slots = [:]
        if isRunning, let entry = history.last(where: { $0["type"]?.text == "assistant" }) { mapSlots(of: entry) }
        return overlap != nil
    }

    /// Adds an older page above, without touching what may still be arriving.
    /// An answer cut between the two pages becomes one again.
    mutating func load(older page: [JSON]) {
        let known = Set(history.compactMap { $0["id"]?.text })
        let before = build(history)
        history = page.filter { !known.contains($0["id"]?.text ?? "") } + history
        let after = build(history)
        let added = after.count - before.count

        if let first = before.first, !messages.isEmpty, after[added].parts.count > first.parts.count {
            let whole = after[added]
            let missing = whole.parts.count - first.parts.count
            messages[0].parts = whole.parts.prefix(missing) + messages[0].parts
            let files = whole.files ?? []
            let rest = (messages[0].files ?? []).filter { !files.contains($0) }
            messages[0].files = (files + rest).isEmpty ? nil : files + rest
            if messages.count == 1 { slots = slots.mapValues { $0 + missing } }
        }
        messages = after.prefix(added) + messages
    }

    private func build(_ history: [JSON]) -> [ChatMessage] {
        var built: [ChatMessage] = []
        for entry in history {
            let id = entry["id"]?.text ?? UUID().uuidString
            switch entry["type"]?.text {
            case "user":
                var question = ChatMessage(id: id, role: .user, date: Self.date(entry))
                if case let .array(files) = entry["files"] {
                    question.pictures = files.enumerated().compactMap { index, file in
                        Self.picture(file["uri"]?.text ?? file["url"]?.text, id: "\(id)-\(index)")
                    }
                }
                built.append(Self.question(question, entry["text"]?.text ?? ""))
            case "assistant":
                if built.last?.role != .assistant { built.append(ChatMessage(id: id, role: .assistant, date: Self.date(entry))) }
                let last = built.count - 1
                if case let .array(content) = entry["content"] { built[last].parts += content.compactMap(part) }
                if let error = entry["error"] {
                    built[last].status = .failed
                    built[last].error = error["message"]?.text
                }
            case "compaction":
                if let summary = Self.summary(entry, id: id) { built.append(summary) }
            default: continue
            }
        }
        return built.map { $0.role == .assistant ? withFiles($0) : $0 }
    }

    mutating func apply(_ event: MachineEvent) {
        let message = event["assistantMessageID"] ?? ""
        let ordinal: Int = if case let .int(value) = event.data["ordinal"] { value } else { 0 }

        switch event.type {
        case "session.execution.started":
            isRunning = true
            ensureAnswer()
        case "session.compaction.started": beginSummary()
        case "session.compaction.ended": endSummary(event["text"])
        case "session.compaction.failed": endSummary(nil)
        case "session.text.started": slot("\(message)-text-\(ordinal)", .text(""))
        case "session.text.delta":
            edit("\(message)-text-\(ordinal)", .text("")) { if case let .text(text) = $0 { $0 = .text(text + (event["delta"] ?? "")) } }
        case "session.text.ended":
            edit("\(message)-text-\(ordinal)", .text("")) { $0 = .text(event["text"] ?? "") }
            messages[messages.count - 1] = withFiles(messages[messages.count - 1])
        case "session.reasoning.started": slot("\(message)-reasoning-\(ordinal)", .reasoning(""))
        case "session.reasoning.delta":
            edit("\(message)-reasoning-\(ordinal)", .reasoning("")) { if case let .reasoning(text) = $0 { $0 = .reasoning(text + (event["delta"] ?? "")) } }
        case "session.reasoning.ended":
            edit("\(message)-reasoning-\(ordinal)", .reasoning("")) { $0 = .reasoning(event["text"] ?? "") }
        case "session.tool.input.started":
            slot("tool-\(event["id"] ?? "")", .tool(.init(id: event["id"] ?? "", name: event["name"] ?? "", input: "", output: "", state: .running)))
        case "session.tool.called":
            let input = short(Self.summary(event.data["input"]))
            tool(event) { $0.input = input }
        case "session.tool.success":
            tool(event) { $0.state = .done; $0.output = Self.output(event.data["content"]) }
        case "session.tool.failed":
            tool(event) { $0.state = .failed; $0.output = event.data["error"]?["message"]?.text ?? event["error"] ?? Self.output(event.data["content"]) }
        case "permission.asked":
            if let permission = MachinePermission(event.data), !permissions.contains(where: { $0.id == permission.id }) { permissions.append(permission) }
        case "permission.replied": removePermission(event["requestID"] ?? "")
        case "session.execution.succeeded", "session.execution.interrupted":
            isRunning = false
            permissions = []
            finish(.completed)
        case "session.execution.failed":
            fail(event.data["error"]?["message"]?.text ?? "La Mac no pudo terminar. Revisa que el modelo esté prendido.")
        default: break
        }
    }

    var isSummarizing: Bool { messages.contains { $0.role == .summary && $0.isWorking } }

    /// An answer that already said something stays above; an empty one waits below.
    mutating func beginSummary() {
        guard !isSummarizing else { return }
        let summary = ChatMessage(id: "summary-\(UUID().uuidString)", role: .summary, status: .pending)
        if let last = messages.last, last.role == .assistant, last.isWorking {
            if last.parts.isEmpty {
                messages.insert(summary, at: messages.count - 1)
                return
            }
            messages[messages.count - 1].status = .completed
        }
        messages.append(summary)
    }

    /// One that didn't work out changed nothing, so it leaves no trace.
    mutating func endSummary(_ text: String?) {
        guard let index = messages.lastIndex(where: { $0.role == .summary && $0.isWorking }) else { return }
        if let text {
            messages[index].text = text
            messages[index].status = .completed
        } else {
            messages.remove(at: index)
        }
    }

    private static func summary(_ entry: JSON, id: String) -> ChatMessage? {
        let status = entry["status"]?.text
        guard status == "completed" || status == "running" else { return nil }
        var summary = ChatMessage(id: id, role: .summary, status: status == "running" ? .pending : .completed, date: date(entry))
        summary.text = entry["summary"]?.text ?? ""
        return summary
    }

    private mutating func ensureAnswer() {
        if messages.last?.role != .assistant {
            messages.append(ChatMessage(id: "answer-\(UUID().uuidString)", role: .assistant))
            slots = [:]
        }
        messages[messages.count - 1].status = .pending
    }

    private mutating func finish(_ status: ChatMessage.Status, error: String? = nil) {
        guard let last = messages.indices.last, messages[last].role == .assistant else { return }
        messages[last].status = status
        messages[last].activity = nil
        messages[last].error = error
        for index in messages[last].parts.indices {
            if case var .tool(run) = messages[last].parts[index], run.state == .running {
                run.state = .failed
                messages[last].parts[index] = .tool(run)
            }
        }
    }

    private func short(_ text: String) -> String {
        guard let directory, !directory.isEmpty else { return text }
        return text.replacingOccurrences(of: directory + "/", with: "")
    }

    @discardableResult
    private mutating func slot(_ key: String, _ initial: ChatMessage.Part) -> Int {
        ensureAnswer()
        if let index = slots[key] { return index }
        messages[messages.count - 1].parts.append(initial)
        let index = messages[messages.count - 1].parts.count - 1
        slots[key] = index
        return index
    }

    private mutating func edit(_ key: String, _ initial: ChatMessage.Part, _ change: (inout ChatMessage.Part) -> Void) {
        let index = slot(key, initial)
        change(&messages[messages.count - 1].parts[index])
    }

    private mutating func tool(_ event: MachineEvent, _ change: (inout ChatMessage.ToolRun) -> Void) {
        let id = event["id"] ?? ""
        edit("tool-\(id)", .tool(.init(id: id, name: event["name"] ?? "", input: "", output: "", state: .running))) { part in
            if case var .tool(run) = part {
                change(&run)
                part = .tool(run)
            }
        }
    }

    /// After a reload mid-answer, later pieces still have to find their block.
    private mutating func mapSlots(of entry: JSON) {
        guard let id = entry["id"]?.text, case let .array(content) = entry["content"], let last = messages.last else { return }
        let offset = last.parts.count - content.compactMap(part).count
        var counts = ["text": 0, "reasoning": 0]
        for (index, item) in content.enumerated() {
            let type = item["type"]?.text ?? ""
            if type == "tool" {
                slots["tool-\(item["id"]?.text ?? "")"] = offset + index
            } else if let ordinal = counts[type] {
                slots["\(id)-\(type)-\(ordinal)"] = offset + index
                counts[type] = ordinal + 1
            }
        }
    }

    private func part(_ item: JSON) -> ChatMessage.Part? {
        switch item["type"]?.text {
        case "text": return .text(item["text"]?.text ?? "")
        case "reasoning": return .reasoning(item["text"]?.text ?? "")
        case "tool":
            let state = item["state"]
            let status: ChatMessage.ToolRun.State = switch state?["status"]?.text {
            case "completed": .done
            case "error", "failed": .failed
            default: .running
            }
            return .tool(.init(
                id: item["id"]?.text ?? UUID().uuidString, name: item["name"]?.text ?? "", input: short(Self.summary(state?["input"])),
                output: state?["error"]?["message"]?.text ?? Self.output(state?["content"]), state: status
            ))
        default: return nil
        }
    }

    /// The one argument that says what a tool is doing.
    private static func summary(_ input: JSON?) -> String {
        for key in ["command", "filePath", "path", "file", "pattern", "query", "url", "description"] {
            if let text = input?[key]?.text?.orNil { return text }
        }
        guard case let .object(fields) = input else { return "" }
        return fields.sorted { $0.key < $1.key }.compactMap { $0.value.text?.orNil }.first ?? ""
    }

    private static func output(_ content: JSON?) -> String {
        guard case let .array(items) = content else { return "" }
        let text = items.compactMap { $0["text"]?.text }.joined(separator: "\n").trimmed
        return String(text.prefix(longestOutput))
    }

    private static func date(_ entry: JSON) -> Date {
        switch entry["time"]?["created"] {
        case let .int(value): Date(timeIntervalSince1970: Double(value) / 1000)
        case let .double(value): Date(timeIntervalSince1970: value / 1000)
        default: .now
        }
    }

    private static func picture(_ uri: String?, id: String) -> ChatMessage.Picture? {
        guard let uri, uri.hasPrefix("data:image"), let comma = uri.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(uri[uri.index(after: comma)...])).map { .init(id: id, local: $0) }
    }
}
