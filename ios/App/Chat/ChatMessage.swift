import Foundation

/// One turn on screen, whoever answers it. An answer is a list of parts
/// because the Mac thinks, runs things and writes in alternation.
nonisolated struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case user, assistant
        /// Where the Mac condensed everything above to make room.
        case summary
    }
    enum Status: String, Codable, Sendable { case sending, pending, completed, failed }

    enum Part: Codable, Equatable, Sendable {
        case text(String)
        case reasoning(String)
        case tool(ToolRun)
    }

    struct ToolRun: Codable, Equatable, Sendable, Identifiable {
        enum State: String, Codable, Sendable { case running, done, failed }
        var id: String
        var name: String
        var input: String
        var output: String
        var state: State
    }

    struct Picture: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var url: URL?
        var local: Data?
    }

    /// A file on the Mac.
    struct File: Codable, Equatable, Sendable, Identifiable {
        var path: String
        var id: String { path }
        var name: String { URL(filePath: path).lastPathComponent }
    }

    struct Audio: Codable, Equatable, Sendable {
        var url: URL?
        /// Where the Mac keeps it, for the notes sent there.
        var path: String?
        var duration: Double
        var transcript: String?
    }

    var id: String
    var remoteID: Int?
    var role: Role
    var parts: [Part] = []
    var pictures: [Picture] = []
    var files: [File]?
    var audio: Audio?
    var expenses: [Expense] = []
    var status: Status = .completed
    var error: String?
    /// What the assistant is busy with before it has anything to say.
    var activity: String?
    var date: Date = .now

    var text: String {
        get {
            parts.compactMap { if case let .text(text) = $0 { text } else { nil } }.joined(separator: "\n\n")
        }
        set { parts = newValue.isEmpty ? [] : [.text(newValue)] }
    }

    var isWorking: Bool { status == .pending || status == .sending }
}

nonisolated extension [ChatMessage] {
    /// Where to start so that what goes before `end` fills a few screens. One
    /// answer can have dozens of steps, so those are what counts.
    func startOfStretch(before end: Int, steps: Int = 40) -> Int {
        var start = end
        var total = 0
        while start > 0, total < steps {
            start -= 1
            total += Swift.max(1, self[start].parts.count)
        }
        return start
    }
}

/// A message as the family API sends it.
nonisolated struct HomeMessage: Decodable, Sendable {
    struct Image: Decodable, Sendable { let id: Int; let url: URL }
    struct Audio: Decodable, Sendable { let url: URL; let duration: Double? }

    let id: Int
    let chatId: String?
    let role: ChatMessage.Role
    let content: String?
    let transcript: String?
    let status: String
    let error: String?
    let clientKey: String?
    let images: [Image]
    let audio: Audio?
    let expenses: [Expense]
    let createdAt: Date?
    let truncated: Bool?

    var chatMessage: ChatMessage {
        var message = ChatMessage(id: clientKey ?? "remote-\(id)", remoteID: id, role: role)
        message.text = content ?? ""
        message.pictures = images.map { .init(id: "\($0.id)", url: $0.url) }
        message.audio = audio.map { .init(url: $0.url, duration: ($0.duration ?? 0) / 1000, transcript: transcript) }
        message.expenses = expenses
        message.status = switch status {
        case "completed": .completed
        case "failed": .failed
        default: .pending
        }
        message.date = createdAt ?? .now
        return message
    }
}

/// What the person is about to send.
struct Draft: Equatable {
    struct Photo: Identifiable, Equatable {
        let id = UUID()
        let data: Data
    }

    /// A copy the app keeps until it is sent.
    struct File: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        var name: String { url.lastPathComponent }
    }

    var text = ""
    var files: [File] = []
    var photos: [Photo] = []
    var recording: Recording?

    struct Recording: Equatable {
        let url: URL
        let duration: TimeInterval
    }

    var isEmpty: Bool { text.trimmed.isEmpty && photos.isEmpty && files.isEmpty && recording == nil }
}
