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
    /// Where each streamed block landed: message, kind and position.
    private var slots: [String: Int] = [:]

    mutating func ask(_ text: String, pictures: [ChatMessage.Picture], files: [ChatMessage.File] = []) -> String {
        let id = UUID().uuidString
        var question = ChatMessage(id: id, role: .user, pictures: pictures)
        question.text = text
        question.files = files.isEmpty ? nil : files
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

    /// The files now have a place on the Mac, where their cards open them from.
    mutating func sent(_ question: String) {
        guard let index = messages.lastIndex(where: { $0.role == .user }) else { return }
        messages[index] = Self.question(messages[index], question)
        messages[messages.count - 1].activity = nil
    }

    /// A photo is already on screen, so its file isn't listed.
    private static func question(_ message: ChatMessage, _ text: String) -> ChatMessage {
        var message = message
        let (written, files) = MachineFiles.read(question: text)
        message.text = written
        let listed = files.dropLast(min(files.count, message.pictures.count))
        message.files = listed.isEmpty ? nil : Array(listed)
        return message
    }

    /// Cards for the files an answer links.
    private mutating func collectFiles(at index: Int) {
        var files = messages[index].files ?? []
        for (position, part) in messages[index].parts.enumerated() {
            guard case let .text(text) = part else { continue }
            let (clean, linked) = MachineFiles.read(answer: text, directory: directory)
            if linked.isEmpty { continue }
            messages[index].parts[position] = .text(clean)
            files += linked.filter { !files.contains($0) }
        }
        messages[index].files = files.isEmpty ? nil : files
    }

    mutating func fail(_ message: String) {
        isRunning = false
        permissions = []
        finish(.failed, error: message)
    }

    mutating func removePermission(_ id: String) { permissions.removeAll { $0.id == id } }
    mutating func setPermissions(_ list: [MachinePermission]) { permissions = list }

    /// Rebuilds everything from the server's history.
    mutating func load(_ history: [JSON]) {
        var rebuilt: [ChatMessage] = []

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
                rebuilt.append(Self.question(question, entry["text"]?.text ?? ""))
            case "assistant":
                if rebuilt.last?.role != .assistant { rebuilt.append(ChatMessage(id: id, role: .assistant, date: Self.date(entry))) }
                let last = rebuilt.count - 1
                if case let .array(content) = entry["content"] { rebuilt[last].parts += content.compactMap(part) }
                if let error = entry["error"] {
                    rebuilt[last].status = .failed
                    rebuilt[last].error = error["message"]?.text
                }
            default: continue
            }
        }

        // Keep identities, so the screen doesn't jump when it reconciles.
        for index in rebuilt.indices where index < messages.count && messages[index].role == rebuilt[index].role {
            rebuilt[index].id = messages[index].id
            if rebuilt[index].pictures.isEmpty { rebuilt[index].pictures = messages[index].pictures }
        }

        isRunning = switch history.last?["type"]?.text {
        case "user", "assistant": true
        default: false
        }
        if isRunning {
            if rebuilt.last?.role != .assistant { rebuilt.append(ChatMessage(id: "answer-\(UUID().uuidString)", role: .assistant)) }
            rebuilt[rebuilt.count - 1].status = .pending
        }
        messages = rebuilt
        for index in messages.indices where messages[index].role == .assistant { collectFiles(at: index) }
        slots = [:]
        if isRunning, let entry = history.last(where: { $0["type"]?.text == "assistant" }) { mapSlots(of: entry) }
    }

    mutating func apply(_ event: MachineEvent) {
        let message = event["assistantMessageID"] ?? ""
        let ordinal: Int = if case let .int(value) = event.data["ordinal"] { value } else { 0 }

        switch event.type {
        case "session.execution.started":
            isRunning = true
            ensureAnswer()
        case "session.text.started": slot("\(message)-text-\(ordinal)", .text(""))
        case "session.text.delta":
            edit("\(message)-text-\(ordinal)", .text("")) { if case let .text(text) = $0 { $0 = .text(text + (event["delta"] ?? "")) } }
        case "session.text.ended":
            edit("\(message)-text-\(ordinal)", .text("")) { $0 = .text(event["text"] ?? "") }
            collectFiles(at: messages.count - 1)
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

    private mutating func ensureAnswer() {
        if messages.last?.role != .assistant { messages.append(ChatMessage(id: "answer-\(UUID().uuidString)", role: .assistant)) }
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
        return items.compactMap { $0["text"]?.text }.joined(separator: "\n").trimmed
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
