import AVFoundation
import UIKit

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
    /// A call or another app took the microphone. What was said is kept.
    private(set) var isPaused = false
    private(set) var levels: [Float] = []
    private(set) var duration: TimeInterval = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meter: Task<Void, Never>?

    func start() async throws {
        #if DEBUG
        if let sample = Self.sample { return pretend(sample) }
        #endif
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

        began()
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, let recorder = self.recorder, !Task.isCancelled else { return }
                guard recorder.isRecording else { self.isPaused = true; return }
                recorder.updateMeters()
                self.duration = recorder.currentTime
                self.levels.append(max(0, 1 + recorder.averagePower(forChannel: 0) / 45))
                if self.levels.count > 120 { self.levels.removeFirst() }
            }
        }
    }

    private func began() {
        levels = []
        duration = 0
        isPaused = false
        isRecording = true
        // The screen turning off would end a long note.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func finish() -> Draft.Recording? {
        #if DEBUG
        if let sample = Self.sample {
            end()
            return .init(url: sample, duration: (try? AVAudioPlayer(contentsOf: sample).duration) ?? 0)
        }
        #endif
        guard let recorder else { return nil }
        // Stopped by something else, the recorder no longer knows its length.
        let length = max(duration, recorder.currentTime)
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
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    #if DEBUG
    /// A recording to use instead of the microphone, which simulators lack.
    private static var sample: URL? { ProcessInfo.processInfo.environment["VOICE_SAMPLE"]?.orNil.map { URL(filePath: $0) } }

    private func pretend(_: URL) {
        began()
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, self.isRecording else { return }
                self.duration += 0.06
                self.levels.append(Float(abs(sin(self.duration * 5) * cos(self.duration * 1.7))))
                if self.levels.count > 120 { self.levels.removeFirst() }
            }
        }
    }
    #endif
}
