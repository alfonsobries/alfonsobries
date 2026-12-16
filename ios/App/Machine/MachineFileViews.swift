import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Files in a conversation with the Mac. Touching one brings it to the phone
/// and opens it, with the system's own buttons to save or share it.
struct FileCards: View {
    let files: [ChatMessage.File]
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            ForEach(files) { FileCard(file: $0) }
        }
    }
}

private struct FileCard: View {
    let file: ChatMessage.File

    @Environment(Machine.self) private var machine
    @State private var isLoading = false
    @State private var opened: URL?
    @State private var problem: String?

    var body: some View {
        Button { Task { await open() } } label: {
            HStack(spacing: 12) {
                FileIcon(name: file.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(problem ?? FileIcon.kind(of: file.name)).font(.caption).foregroundStyle(problem == nil ? Color.secondary : .red)
                }
                Spacer(minLength: 8)
                if isLoading { ProgressView() } else { Image(systemName: problem == nil ? "arrow.down.circle" : "arrow.clockwise").font(.title3).foregroundStyle(.secondary) }
            }
            .padding(12)
            .frame(maxWidth: 320, minHeight: 60)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(isLoading)
        .accessibilityHint("Abre el archivo")
        .quickLookPreview($opened)
    }

    private func open() async {
        isLoading = true
        defer { isLoading = false }
        do {
            opened = try await machine.download(file.path)
            problem = nil
        } catch is CancellationError {
        } catch APIError.offline {
            problem = "Tu Mac no responde."
        } catch APIError.rejected(status: 404, message: _) {
            problem = "Ya no está en la Mac."
        } catch {
            problem = "No se pudo abrir."
        }
    }
}

struct FileIcon: View {
    let name: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(color.gradient, in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    private static func type(of name: String) -> UTType? { UTType(filenameExtension: (name as NSString).pathExtension) }

    static func kind(of name: String) -> String {
        type(of: name)?.localizedDescription?.capitalizedFirst ?? "Archivo"
    }

    private var look: (String, Color) {
        guard let type = Self.type(of: name) else { return ("doc.fill", .gray) }
        if type.conforms(to: .pdf) { return ("doc.richtext.fill", .red) }
        if type.conforms(to: .image) { return ("photo.fill", .blue) }
        if type.conforms(to: .audiovisualContent) { return (type.conforms(to: .audio) ? "waveform" : "film.fill", .purple) }
        if type.conforms(to: .spreadsheet) || type.conforms(to: .commaSeparatedText) { return ("tablecells.fill", .green) }
        if type.conforms(to: .archive) { return ("doc.zipper", .brown) }
        if type.conforms(to: .sourceCode) || type.conforms(to: .json) { return ("chevron.left.forwardslash.chevron.right", .indigo) }
        return ("doc.text.fill", .gray)
    }

    private var symbol: String { look.0 }
    private var color: Color { look.1 }
}
