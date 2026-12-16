import AVFoundation
import SwiftUI

@Observable
final class VoiceRecorder {
    enum Failure: LocalizedError {
        case denied, unavailable
        var errorDescription: String? {
            switch self {
            case .denied: "La app no tiene permiso para usar el micrófono. Actívalo en Ajustes."
            case .unavailable: "El micrófono está ocupado. Intenta de nuevo."
            }
        }
    }

    private(set) var isRecording = false
    private(set) var levels: [Float] = []
    private(set) var duration: TimeInterval = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meter: Task<Void, Never>?

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.denied }
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")

        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try AVAudioSession.sharedInstance().setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw Failure.unavailable }
            self.recorder = recorder
        } catch {
            throw Failure.unavailable
        }

        levels = []
        duration = 0
        isRecording = true
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, let recorder = self.recorder, !Task.isCancelled else { return }
                recorder.updateMeters()
                self.duration = recorder.currentTime
                self.levels.append(max(0, 1 + recorder.averagePower(forChannel: 0) / 45))
                if self.levels.count > 120 { self.levels.removeFirst() }
            }
        }
    }

    func finish() -> Draft.Recording? {
        guard let recorder else { return nil }
        let length = recorder.currentTime
        let url = recorder.url
        end()
        // Shorter than this is a tap by mistake.
        return length >= 0.7 ? .init(url: url, duration: length) : nil
    }

    func cancel() {
        let url = recorder?.url
        end()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func end() {
        meter?.cancel()
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// A voice note in the chat, with what it said underneath.
struct AudioNote: View {
    let audio: ChatMessage.Audio
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)).frame(width: 20)
                    Text("Nota de voz")
                    Text(Format.duration(audio.duration)).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            if let transcript = audio.transcript?.orNil { Text(transcript) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard (note.object as? AVPlayerItem) === player?.currentItem else { return }
            isPlaying = false
            player?.seek(to: .zero)
        }
        .onDisappear { player?.pause(); isPlaying = false }
    }

    private func toggle() {
        if isPlaying {
            player?.pause()
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            if player == nil { player = AVPlayer(url: audio.url) }
            player?.play()
        }
        isPlaying.toggle()
    }
}
