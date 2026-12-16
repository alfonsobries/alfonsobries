import PhotosUI
import SwiftUI

struct Composer: View {
    @Binding var draft: Draft
    var isWriting: FocusState<Bool>.Binding
    let isResponding: Bool
    let acceptsAudio: Bool
    let send: () -> Void
    let stop: () -> Void

    @State private var picked: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isTakingPhoto = false
    @State private var recorder = VoiceRecorder()
    @State private var problem: String?

    private static let limit = 4

    var body: some View {
        Group {
            if recorder.isRecording { recordingBar } else { writingBar }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        .animation(.snappy(duration: 0.25), value: recorder.isRecording)
        .animation(.snappy(duration: 0.25), value: draft.photos)
        .photosPicker(isPresented: $isPickingPhotos, selection: $picked, maxSelectionCount: max(1, Self.limit - draft.photos.count), matching: .images)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .fullScreenCover(isPresented: $isTakingPhoto) {
            Camera { image in add(image) }.ignoresSafeArea()
        }
        .problem("No se pudo", $problem)
    }

    private var writingBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !draft.photos.isEmpty { thumbnails }
            HStack(alignment: .bottom, spacing: 2) {
                Menu {
                    if Camera.isAvailable { Button("Tomar foto", systemImage: "camera") { isTakingPhoto = true } }
                    Button("Elegir fotos", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
                } label: {
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium)).frame(width: 44, height: 52).contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .disabled(draft.photos.count >= Self.limit)
                .accessibilityLabel("Agregar foto")

                TextField("Pregunta lo que quieras", text: $draft.text, axis: .vertical)
                    .lineLimit(1 ... 7)
                    .focused(isWriting)
                    .padding(.vertical, 15)

                trailing
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if isResponding {
            RoundButton(icon: "stop.fill", label: "Detener", action: stop)
        } else if draft.isEmpty, acceptsAudio {
            Button("Nota de voz", systemImage: "mic") { record() }
                .labelStyle(.iconOnly)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 52)
                .contentShape(.rect)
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

    private var recordingBar: some View {
        HStack(spacing: 10) {
            Button("Cancelar", systemImage: "trash") { recorder.cancel() }
                .labelStyle(.iconOnly).font(.system(size: 18, weight: .medium)).foregroundStyle(.primary)
                .frame(width: 44, height: 52).contentShape(.rect)
            Waveform(levels: recorder.levels).frame(height: 26)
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
        isWriting.wrappedValue = false
        Task {
            do { try await recorder.start() } catch { problem = error.localizedDescription }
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
