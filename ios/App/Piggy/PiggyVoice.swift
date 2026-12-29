import AudioToolbox
import AVFoundation

/// Reads aloud for who can't read yet, and only when touched.
@Observable
final class PiggyVoice {
    private(set) var isSpeaking = false
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var ending: SpeechEnding?
    /// Loaded once, the first time it sounds.
    private static let clink: SystemSoundID = {
        var sound: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: "clink", withExtension: "wav") { AudioServicesCreateSystemSoundID(url as CFURL, &sound) }
        return sound
    }()

    init() {
        ending = SpeechEnding { [weak self] in Task { @MainActor in self?.finish() } }
        synthesizer.delegate = ending
    }

    func say(_ text: String) {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "es-MX")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.88
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    /// Follows the silent switch, unlike the voice.
    func playClink() { AudioServicesPlaySystemSound(Self.clink) }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }

    private func finish() {
        guard !synthesizer.isSpeaking else { return }
        isSpeaking = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private nonisolated final class SpeechEnding: NSObject, AVSpeechSynthesizerDelegate {
    private let action: @Sendable () -> Void

    init(action: @escaping @Sendable () -> Void) { self.action = action }

    func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { action() }
    func speechSynthesizer(_: AVSpeechSynthesizer, didCancel _: AVSpeechUtterance) { action() }
}
