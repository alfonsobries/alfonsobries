import AVFoundation
import SwiftUI

/// A voice note in the chat, with what it said underneath.
struct AudioNote: View {
    let audio: ChatMessage.Audio
    @State private var player = NotePlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { Task { await player.toggle(audio) } } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 36, height: 36)
                        .background(Color.primary, in: .circle)
                        .padding(4)
                        .contentShape(.circle)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(player.isPlaying ? "Pausar nota de voz" : "Escuchar nota de voz")

                NoteWave(levels: player.levels, progress: player.progress) { player.seek(to: $0) }
                    .frame(width: 132, height: 30)
                    .accessibilityHidden(true)

                Text(Format.duration(player.position > 0 ? player.position : audio.duration))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dura \(Int(audio.duration.rounded())) segundos")
            }
            if let transcript = audio.transcript?.orNil {
                Text(transcript)
                    .contextMenu { Button("Copiar", systemImage: "doc.on.doc") { UIPasteboard.general.string = transcript } }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
        .task(id: audio.path ?? audio.url?.path()) { await player.prepare(audio) }
        .onDisappear { player.pause() }
        .problem("Nota de voz", $player.problem)
    }
}

/// How loud it is over time. Touch it to go to that moment.
private struct NoteWave: View {
    let levels: [Float]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(NotePlayer.bars)
            for index in 0 ..< NotePlayer.bars {
                let level = index < levels.count ? CGFloat(levels[index]) : 0
                let height = max(3, level * size.height)
                let bar = CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2, width: step * 0.6, height: height)
                let isHeard = Double(index) / Double(NotePlayer.bars) < progress
                context.fill(Path(roundedRect: bar, cornerRadius: step * 0.3), with: .color(.primary.opacity(isHeard ? 1 : 0.3)))
            }
        }
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SpatialTapGesture().onEnded { go($0.location.x) })
        .gesture(DragGesture(minimumDistance: 10).onChanged { go($0.location.x) })
        .animation(.smooth(duration: 0.25), value: levels)
    }

    @State private var width: CGFloat = 1

    private func go(_ x: CGFloat) { seek(min(1, max(0, x / max(1, width)))) }
}

/// Plays one note. Starting it stops any other.
@Observable
final class NotePlayer {
    nonisolated static let bars = 30
    private static weak var current: NotePlayer?

    private(set) var isPlaying = false
    private(set) var position: TimeInterval = 0
    private(set) var levels: [Float] = []
    var problem: String?
    var progress: Double { player.map { $0.duration > 0 ? position / $0.duration : 0 } ?? 0 }

    private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?

    @discardableResult
    func prepare(_ audio: ChatMessage.Audio) async -> Bool {
        if player != nil { return true }
        guard let file = try? await NoteFile.local(audio), let player = try? AVAudioPlayer(contentsOf: file) else { return false }
        self.player = player
        levels = await NoteFile.levels(of: file, bars: Self.bars)
        return true
    }

    func toggle(_ audio: ChatMessage.Audio) async {
        if isPlaying { return pause() }
        guard await prepare(audio) else { return problem = audio.path == nil ? "No se pudo abrir la nota." : "Tu Mac guarda esta nota y ahora no responde." }
        if Self.current !== self { Self.current?.pause() }
        Self.current = self
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard player?.play() == true else { return problem = "No se pudo reproducir la nota." }
        isPlaying = true
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled, let player = self.player else { return }
                guard player.isPlaying else { return self.stopped() }
                self.position = player.currentTime
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        player?.pause()
        end()
    }

    func seek(to fraction: Double) {
        guard let player else { return }
        player.currentTime = fraction * player.duration
        position = player.currentTime
    }

    /// It got to its end, or a call stopped it halfway.
    private func stopped() {
        position = player?.currentTime ?? 0
        end()
    }

    private func end() {
        clock?.cancel()
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// The recording on this phone, brought from the Mac or the family API the
/// first time and kept while the system has room.
nonisolated enum NoteFile {
    static func local(_ audio: ChatMessage.Audio) async throws -> URL {
        if let url = audio.url, url.isFileURL, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }

        let folder = URL.cachesDirectory.appending(path: "notes")
        guard let place = audio.path ?? audio.url?.path(percentEncoded: false) else { throw CocoaError(.fileNoSuchFile) }
        let kept = folder.appending(path: place.replacingOccurrences(of: "/", with: "_"))
        if FileManager.default.fileExists(atPath: kept.path(percentEncoded: false)) { return kept }

        let brought: URL
        if let path = audio.path {
            brought = try await Machine.shared.download(path)
        } else if let url = audio.url, !url.isFileURL {
            let (file, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CocoaError(.fileReadUnknown) }
            brought = file
        } else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.moveItem(at: brought, to: kept)
        return kept
    }

    /// From 0 to 1, against the loudest part, so a soft voice is seen too.
    @concurrent static func levels(of file: URL, bars: Int) async -> [Float] {
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { return [] }
        let size = AVAudioFrameCount(max(1, audio.length / AVAudioFramePosition(bars)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: size) else { return [] }
        var powers: [Float] = []
        while powers.count < bars, (try? audio.read(into: buffer, frameCount: size)) != nil, buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] {
            var sum: Float = 0
            for index in stride(from: 0, to: Int(buffer.frameLength), by: 8) { sum += samples[index] * samples[index] }
            powers.append((sum * 8 / Float(buffer.frameLength)).squareRoot())
        }
        let loudest = powers.max() ?? 0
        return loudest > 0 ? powers.map { ($0 / loudest).squareRoot() } : []
    }
}
