import PhotosUI
import SwiftUI

struct Composer: View {
    @Binding var draft: Draft
    @Binding var isWriting: Bool
    let isResponding: Bool
    let acceptsAudio: Bool
    let acceptsFiles: Bool
    let send: () -> Void
    let stop: () -> Void

    @State private var picked: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isTakingPhoto = false
    @State private var isPickingFiles = false
    @State private var recorder = VoiceRecorder()
    @State private var problem: String?
    @State private var missing: Permission?

    private static let limit = 4

    var body: some View {
        Group {
            if recorder.isRecording { recordingBar } else { writingBar }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        .animation(.snappy(duration: 0.25), value: recorder.isRecording)
        .sensoryFeedback(.impact(weight: .light), trigger: recorder.isRecording)
        .onDisappear { recorder.cancel() }
        .animation(.snappy(duration: 0.25), value: draft.photos)
        .photosPicker(isPresented: $isPickingPhotos, selection: $picked, maxSelectionCount: max(1, Self.limit - draft.photos.count), matching: .images)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .animation(.snappy(duration: 0.25), value: draft.files)
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in Task { await add(result) } }
        .fullScreenCover(isPresented: $isTakingPhoto) {
            Camera { image in add(image) }.ignoresSafeArea()
        }
        .problem("No se pudo", $problem)
        .permissionAlert($missing)
    }

    private var writingBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !draft.photos.isEmpty { thumbnails }
            if !draft.files.isEmpty { fileChips }
            HStack(alignment: .bottom, spacing: 2) {
                Menu {
                    Section {
                        if Camera.isAvailable { Button("Tomar foto", systemImage: "camera") { Task { if await Permission.camera() { isTakingPhoto = true } else { missing = .camera } } } }
                        Button("Elegir fotos", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                    }
                    .disabled(draft.photos.count >= Self.limit)
                    if acceptsFiles { Button("Elegir archivos", systemImage: "folder") { isPickingFiles = true } }
                } label: {
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium)).frame(width: 44, height: 52).contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .disabled(!acceptsFiles && draft.photos.count >= Self.limit)
                .accessibilityLabel(acceptsFiles ? "Agregar foto o archivo" : "Agregar foto")

                ComposerField(placeholder: "Pregunta lo que quieras", text: $draft.text, isFocused: $isWriting) { images in
                    for image in images where draft.photos.count < Self.limit { add(image) }
                }

                trailing
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if isResponding {
            RoundButton(icon: "stop.fill", label: "Detener", action: stop)
        } else if draft.text.trimmed.isEmpty, acceptsAudio {
            Button("Nota de voz", systemImage: "mic") { record() }
                .labelStyle(.iconOnly)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 52)
                .contentShape(.rect)
            // Photos and files can go alone or with a note about them.
            if !draft.isEmpty { RoundButton(icon: "arrow.up", label: "Enviar", action: send) }
        } else {
            RoundButton(icon: "arrow.up", label: "Enviar", action: send).disabled(draft.isEmpty)
        }
    }

    private var thumbnails: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.photos) { photo in
                    PictureView(picture: .init(id: photo.id.uuidString, local: photo.data), side: 72)
                        .frame(width: 72, height: 72)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(alignment: .topTrailing) {
                            Button("Quitar foto", systemImage: "xmark") { draft.photos.removeAll { $0.id == photo.id } }
                                .labelStyle(.iconOnly)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(.black.opacity(0.6), in: .circle)
                                .frame(width: 36, height: 36, alignment: .topTrailing)
                                .padding(4)
                        }
                }
            }
            .padding([.horizontal, .top], 12)
        }
        .scrollIndicators(.hidden)
    }

    private var fileChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.files) { file in
                    HStack(spacing: 8) {
                        FileIcon(name: file.name)
                        Text(file.name).font(.subheadline).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .leading).fixedSize()
                        Button("Quitar \(file.name)", systemImage: "xmark") { draft.files.removeAll { $0.id == file.id } }
                            .labelStyle(.iconOnly).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(.rect)
                    }
                    .padding(.leading, 6)
                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 14))
                }
            }
            .padding([.horizontal, .top], 12)
        }
        .scrollIndicators(.hidden)
    }

    private var recordingBar: some View {
        HStack(spacing: 10) {
            Button("Cancelar", systemImage: "trash") { recorder.cancel() }
                .labelStyle(.iconOnly).font(.system(size: 18, weight: .medium)).foregroundStyle(.primary)
                .frame(width: 44, height: 52).contentShape(.rect)
            Waveform(levels: recorder.levels).frame(height: 26)
            if recorder.isPaused { Text("En pausa").font(.subheadline).foregroundStyle(.secondary) }
            Text(Format.duration(recorder.duration)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            RoundButton(icon: "arrow.up", label: "Enviar nota") {
                if let recording = recorder.finish() {
                    draft.recording = recording
                    send()
                }
            }
        }
    }

    private func record() {
        isWriting = false
        Task {
            do { try await recorder.start() } catch VoiceRecorder.Failure.denied { missing = .microphone } catch { problem = error.localizedDescription }
        }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        for item in items where draft.photos.count < Self.limit {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                problem = "Una de las fotos no se pudo abrir."
                continue
            }
            add(image)
        }
    }

    /// The system lends these files only for a moment, so each one is copied.
    private func add(_ result: Result<[URL], Error>) async {
        guard case let .success(urls) = result else { return problem = "No se pudo abrir el archivo." }
        for url in urls {
            if let copy = await Self.copy(url) { draft.files.append(.init(url: copy)) } else { problem = "No se pudo abrir \(url.lastPathComponent)." }
        }
    }

    @concurrent private nonisolated static func copy(_ url: URL) async -> URL? {
        let isLent = url.startAccessingSecurityScopedResource()
        defer { if isLent { url.stopAccessingSecurityScopedResource() } }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let copy = folder.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    private func add(_ image: UIImage) {
        if let data = image.prepared() { draft.photos.append(.init(data: data)) }
    }
}

private struct RoundButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(.systemBackground))
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(isEnabled ? 1 : 0.25), in: .circle)
                .padding(8)
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }
}

private struct Waveform: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 5
            let count = Int(size.width / step)
            let shown = levels.suffix(count)
            for (index, level) in shown.enumerated() {
                let height = max(3, CGFloat(level) * size.height)
                let x = size.width - CGFloat(shown.count - index) * step
                context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - height) / 2, width: 3, height: height), cornerRadius: 1.5), with: .color(.primary))
            }
        }
        .accessibilityLabel("Grabando")
    }
}
