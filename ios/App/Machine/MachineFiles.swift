import Foundation

/// Files travel inside the conversation's text: the Mac links the ones it
/// hands over, and a message lists the ones the phone sent.
nonisolated enum MachineFiles {
    private static let heading = "Archivos que te mando, ya guardados en esta Mac:"

    static func question(_ text: String, sent paths: [String]) -> String {
        guard !paths.isEmpty else { return text }
        return ([text, heading].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n" + paths.map { "- \($0)" }.joined(separator: "\n"))
    }

    /// Takes the list back out, for showing the message as it was written.
    static func read(question: String) -> (text: String, files: [ChatMessage.File]) {
        guard let range = question.range(of: heading + "\n- ", options: .backwards) else { return (question, []) }
        let paths = question[range.upperBound...].components(separatedBy: "\n- ")
        guard paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\n") }) else { return (question, []) }
        return (String(question[..<range.lowerBound]).trimmed, paths.map { ChatMessage.File(path: $0) })
    }

    /// The model reads what was said, and that it was said: a word may be wrong.
    static func question(said text: String, in path: String, seconds: TimeInterval) -> String {
        "\(text)\n\nLo dije en una nota de voz de \(max(1, Int(seconds.rounded()))) s, guardada en esta Mac:\n- \(path)"
    }

    /// Takes the recording back out of a question without its list of files.
    static func readNote(_ question: String) -> (text: String, note: ChatMessage.Audio?) {
        guard let match = question.firstMatch(of: /\n\nLo dije en una nota de voz de (\d+) s, guardada en esta Mac:\n- (\/[^\n]+)$/) else { return (question, nil) }
        let text = String(question[..<match.range.lowerBound])
        return (text, .init(path: String(match.2), duration: Double(match.1) ?? 0, transcript: text))
    }

    /// Marks what was a link, to tell the lines that held nothing else.
    private static let mark = "\u{E000}"

    /// Turns links to the Mac's files into cards. Code is left as it is, and so
    /// are links to the web.
    static func read(answer: String, directory: String?) -> (text: String, files: [ChatMessage.File]) {
        var files: [ChatMessage.File] = []
        let text = answer.replacing(/```[\s\S]*?(?:```|$)|`[^`\n]*`|!?\[([^\]\n]*)\]\(([^)\n]+)\)/) { match in
            guard let target = match.2, let path = path(of: String(target), in: directory) else { return String(match.0) }
            if !files.contains(where: { $0.path == path }) { files.append(.init(path: path)) }
            let label = String(match.1 ?? "").trimmed
            return "\(mark)**\(label.isEmpty ? URL(filePath: path).lastPathComponent : label)**\(mark)"
        }
        guard !files.isEmpty else { return (answer, []) }

        // The card already says what a link on its own line said.
        let lines = text.components(separatedBy: "\n").filter { !$0.contains(/^\s*(?:[-*]\s+)?\x{E000}[^\x{E000}]*\x{E000}\s*$/) }
        let clean = lines.joined(separator: "\n").replacingOccurrences(of: mark, with: "").replacing(/\n{3,}/, with: "\n\n")
        return (clean.trimmed, files)
    }

    private static func path(of link: String, in directory: String?) -> String? {
        var link = link.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        if link.hasPrefix("file://") { link = String(link.dropFirst(7)) }
        // Code gets linked with its line: main.py:12.
        link = link.replacing(/(\.\w+)(?::\d+)+$/) { String($0.1) }
        guard !link.hasPrefix("#"), !link.contains(/^[A-Za-z][A-Za-z0-9+.-]*:/), !link.hasPrefix("//") else { return nil }
        link = link.removingPercentEncoding ?? link
        if link.hasPrefix("/") || link.hasPrefix("~/") { return link }
        guard let directory, !directory.isEmpty, !link.isEmpty else { return nil }
        return URL(filePath: directory).appending(path: link).standardizedFileURL.path(percentEncoded: false)
    }
}
