import Foundation

/// One turn on screen, whoever answers it. An answer is a list of parts
/// because the Mac thinks, runs things and writes in alternation.
nonisolated struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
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

    struct Audio: Codable, Equatable, Sendable {
        var url: URL
        var duration: Double
        var transcript: String?
    }

    var id: String
    var remoteID: Int?
    var role: Role
    var parts: [Part] = []
    var pictures: [Picture] = []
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

    var text = ""
    var photos: [Photo] = []
    var recording: Recording?

    struct Recording: Equatable {
        let url: URL
        let duration: TimeInterval
    }

    var isEmpty: Bool { text.trimmed.isEmpty && photos.isEmpty && recording == nil }
}
