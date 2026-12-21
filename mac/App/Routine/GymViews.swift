import SwiftUI

// MARK: - The cover

/// Fills the screens while it lasts. Only the main one has controls.
struct LockView: View {
    let gym: GymGuard
    let store: RoutineStore
    let isMain: Bool

    private enum Sheet { case progress, photos, emergency }
    @State private var sheet: Sheet?
    @State private var phrase = Int.random(in: 0 ..< 1000)
    @State private var typed = ""
    @State private var photos = GymPhotos.all()

    var body: some View {
        ZStack {
            Backdrop()
            if let outcome = gym.celebration {
                if isMain { Celebration(outcome: outcome, stats: store.stats, done: gym.endCelebration) }
            } else if isMain {
                main.blur(radius: sheet == nil ? 0 : 18).allowsHitTesting(sheet == nil).accessibilityHidden(sheet != nil)
                if let sheet { panel(sheet) }
            } else {
                Text(clock).font(.system(size: 64, weight: .thin, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .animation(.easeOut(duration: 0.3), value: sheet)
        .animation(.easeInOut(duration: 0.4), value: gym.celebration)
        .environment(\.colorScheme, .dark)
        .tint(.green)
    }

    private var clock: String {
        guard case let .locked(until) = gym.phase else { return "0:00" }
        let seconds = max(0, Int(until.timeIntervalSince(gym.now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var main: some View {
        VStack(spacing: 28) {
            Spacer()
            if gym.phase == .checkIn {
                Text("¿Qué hiciste?").font(.system(size: 44, weight: .light, design: .rounded))
                HStack(spacing: 14) {
                    ForEach(RoutineDay.Outcome.answers, id: \.self) { outcome in
                        Button { gym.answer(outcome) } label: {
                            VStack(spacing: 12) {
                                Image(systemName: outcome.icon).font(.system(size: 30, weight: .light)).foregroundStyle(outcome.color)
                                Text(outcome.label).font(.system(size: 15, weight: .medium))
                            }
                            .frame(width: 150, height: 130).background(.white.opacity(0.07), in: .rect(cornerRadius: 18)).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text(clock).font(.system(size: 150, weight: .ultraLight, design: .rounded).monospacedDigit()).contentTransition(.numericText(countsDown: true))
                    .accessibilityLabel("Tiempo restante")
                phrases
            }
            Text(store.stats.headline).font(.headline).foregroundStyle(store.stats.streak > 0 ? .green : .secondary).padding(.top, 20)
            Spacer()
            HStack {
                Button("Progreso", systemImage: "chart.bar") { sheet = .progress }
                if !photos.isEmpty { Button("Fotos", systemImage: "photo") { sheet = .photos } }
                Spacer()
                if gym.phase != .checkIn { Button("Emergencia") { typed = ""; sheet = .emergency }.buttonStyle(.plain).foregroundStyle(.secondary) }
            }
            .controlSize(.large).frame(maxWidth: 900)
        }
        .padding(50)
    }

    @ViewBuilder private var phrases: some View {
        let all = store.routine.phrases ?? []
        if !all.isEmpty {
            HStack(spacing: 24) {
                Button("Frase anterior", systemImage: "chevron.left") { phrase += all.count - 1 }.keyboardShortcut(.leftArrow, modifiers: [])
                Text(all[phrase % all.count]).font(.system(size: 30, design: .serif)).multilineTextAlignment(.center).frame(maxWidth: 720, minHeight: 90)
                Button("Frase siguiente", systemImage: "chevron.right") { phrase += 1 }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
        }
    }

    private func panel(_ sheet: Sheet) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(title(sheet)).font(.title2.weight(.semibold))
                Spacer()
                Button("Cerrar", systemImage: "xmark") { self.sheet = nil }.labelStyle(.iconOnly).keyboardShortcut(.cancelAction)
            }
            switch sheet {
            case .progress: GymProgress(store: store, now: gym.now)
            case .photos: PhotoPager(photos: photos)
            case .emergency:
                TypingChallenge(target: emergency, typed: $typed)
                Button("Desbloquear") { store.answer(.emergency); self.sheet = nil }.controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(!TypingMatch(typed: typed, target: emergency).isComplete).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(28).frame(width: 640).background(Color(white: 0.08).opacity(0.92), in: .rect(cornerRadius: 24))
    }

    private func title(_ sheet: Sheet) -> String {
        switch sheet {
        case .progress: "Tu progreso"
        case .photos: "Fotos"
        case .emergency: "Desbloquear antes de tiempo"
        }
    }

    private var emergency: String { GymText.emergency(store.routine) }
}

/// Pictures kept only in this Mac's folder. They open from a button, never by
/// themselves: the screen may be shared.
nonisolated enum GymPhotos {
    static let folder = URL.applicationSupportDirectory.appending(path: "com.alfonsobries.mac/Fotos", directoryHint: .isDirectory)

    static func all() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { ["jpg", "jpeg", "png", "heic", "webp"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

private struct PhotoPager: View {
    let photos: [URL]
    @State private var index = 0

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05))
                if let image = NSImage(contentsOf: photos[index % photos.count]) {
                    Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 14))
                } else {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(height: 460)
            .accessibilityLabel("Foto \(index % photos.count + 1) de \(photos.count)")
            if photos.count > 1 {
                HStack {
                    Button("Anterior", systemImage: "chevron.left") { index += photos.count - 1 }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button("Siguiente", systemImage: "chevron.right") { index += 1 }.keyboardShortcut(.rightArrow, modifiers: [])
                }
                .labelStyle(.iconOnly).frame(maxWidth: .infinity)
            }
        }
    }
}

private struct Backdrop: View {
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: isStill)) { context in
            let time = isStill ? 0 : context.date.timeIntervalSinceReferenceDate / 9
            MeshGradient(
                width: 3, height: 3,
                points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [Float(0.5 + 0.18 * sin(time)), Float(0.5 + 0.14 * cos(time * 0.8))], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                colors: [
                    Color(red: 0.03, green: 0.04, blue: 0.07), Color(red: 0.05, green: 0.08, blue: 0.13), Color(red: 0.03, green: 0.05, blue: 0.08),
                    Color(red: 0.04, green: 0.10, blue: 0.11), Color(red: 0.08, green: 0.17, blue: 0.18), Color(red: 0.06, green: 0.07, blue: 0.14),
                    Color(red: 0.02, green: 0.03, blue: 0.05), Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.02, green: 0.02, blue: 0.04),
                ]
            )
        }
        .ignoresSafeArea()
    }
}

private struct Celebration: View {
    let outcome: RoutineDay.Outcome
    let stats: RoutineStats
    let done: () -> Void
    @State private var hasAppeared = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: outcome.icon).font(.system(size: 64, weight: .light)).foregroundStyle(outcome.color)
                .symbolEffect(.bounce, value: hasAppeared).scaleEffect(hasAppeared ? 1 : 0.6)
            Text(outcome == .exercise ? "¡Felicidades!" : "Pausa cumplida").font(.system(size: 52, weight: .light, design: .rounded))
            if outcome == .exercise { Text(stats.headline).font(.title2).foregroundStyle(.secondary) }
            Button("Listo", action: done).controlSize(.extraLarge).keyboardShortcut(.defaultAction).padding(.top, 20)
        }
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.4)) { hasAppeared = true } }
        .task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { done() }
        }
    }
}

// MARK: - Notices

private struct NoticeStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(16).glassEffect(in: .rect(cornerRadius: 20)).padding(10)
    }
}

/// Stays until it is answered, so the day can be planned ahead.
struct MorningNotice: View {
    let gym: GymGuard
    let store: RoutineStore
    private enum Step { case ask, move, cancel }
    @State private var step = Step.ask
    @State private var start: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch step {
            case .ask:
                Label("Hoy tienes gimnasio a las \(BlockText.time(store.routine.start(on: gym.now, store.today(gym.now))))", systemImage: "figure.strengthtraining.traditional").font(.headline)
                HStack {
                    Button("Cancelar hoy") { step = .cancel }
                    Button("Cambiar hora") { start = options.first; step = .move }.disabled(options.isEmpty)
                    Spacer()
                    main("OK") { store.change { $0.isSeen = true } }
                }
            case .move:
                HStack {
                    Text("¿A qué hora empieza hoy?").font(.headline)
                    Spacer()
                    Picker("Hora", selection: $start) { ForEach(options, id: \.self) { Text(BlockText.time($0)).tag(Optional($0)) } }.labelsHidden().fixedSize()
                }
                HStack {
                    Button("Volver") { step = .ask }
                    Spacer()
                    main("Guardar") { store.change { $0.startMinutes = start; $0.isSeen = true } }
                }
            case .cancel:
                Text(store.stats.streak > 0 ? "¿Cancelar y terminar tu racha de \(store.stats.streak) \(store.stats.streak == 1 ? "día" : "días")?" : "¿Cancelar el gimnasio de hoy?").font(.headline)
                HStack {
                    Button("Sí, cancelar hoy") { store.answer(.cancelled, reason: "planned") }
                    Spacer()
                    main("No") { step = .ask }
                }
            }
        }
        .controlSize(.large).frame(width: 360).modifier(NoticeStyle())
    }

    private var options: [Int] { store.routine.startOptions(after: gym.now) }

    /// The system's prominent button turns grey in a window without the keyboard.
    private func main(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).fontWeight(.semibold).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 6).background(.tint, in: .capsule) }.buttonStyle(.plain)
    }
}

/// Says nothing else, because the screen may be shared.
struct WarningNotice: View {
    let gym: GymGuard
    let cancel: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle").font(.title3).foregroundStyle(.secondary)
            Text("Pausa en \(minutes) min").fontWeight(.medium).monospacedDigit()
            Spacer()
            Button("Cancelar hoy", action: cancel).buttonStyle(.borderless)
            Button("Ocultar aviso", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .frame(width: 300).modifier(NoticeStyle())
    }

    private var minutes: Int {
        guard case let .warning(_, at) = gym.phase else { return 0 }
        return max(1, Int((at.timeIntervalSince(gym.now) / 60).rounded(.up)))
    }
}

/// Close to the time, cancelling costs typing what is being given up.
struct CancelView: View {
    let store: RoutineStore
    let close: () -> Void
    @State private var typed = ""
    @State private var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Cancelar el gimnasio de hoy").font(.title2.weight(.semibold))
            TypingChallenge(target: target, typed: $typed, height: 64)
            HStack {
                Spacer()
                Button("Volver", action: close).keyboardShortcut(.cancelAction)
                Button("Cancelar hoy") { store.answer(.cancelled); close() }.disabled(!TypingMatch(typed: typed, target: target).isComplete)
            }
            .controlSize(.large)
        }
        .padding(30).frame(width: 520).background(Color(white: 0.08)).environment(\.colorScheme, .dark)
        .onAppear {
            target = GymText.cancel(streak: store.stats.streak)
        }
    }
}

// MARK: - The panel

struct GymCard: View {
    let gym: GymGuard
    let store: RoutineStore
    let open: () -> Void

    var body: some View {
        PanelRow(icon: "figure.strengthtraining.traditional", tint: store.stats.streak > 0 ? .green : .secondary, title: "Gimnasio", detail: GymText.today(store, gym.now), open: open) {
            if store.stats.streak > 0 { Text("\(store.stats.streak)").font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(.green).accessibilityLabel("\(store.stats.streak) días seguidos") }
        }
        .panelCard()
    }
}

struct GymPage: View {
    let gym: GymGuard
    @Bindable var store: RoutineStore
    let back: () -> Void
    @State private var isStarting = false

    var body: some View {
        PageHeader(title: "Gimnasio", back: back) {
            if store.today(gym.now)?.outcome == nil, gym.isOn { Button("Empezar ya") { isStarting = true } }
        }
        if isStarting {
            HStack {
                Text("¿Cubrir la pantalla \(store.routine.length) minutos?")
                Spacer()
                Button("No") { isStarting = false }
                Button("Sí") { isStarting = false; store.startNow() }.buttonStyle(.borderedProminent)
            }
            .panelCard()
        }
        GymProgress(store: store, now: gym.now).panelCard()
        VStack(spacing: 10) {
            HStack {
                Text("Cubrir esta Mac")
                Spacer()
                Toggle("Cubrir esta Mac", isOn: Binding { gym.isOn } set: { gym.turn($0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            GymSchedule(store: store)
        }
        .panelCard()
        .disabled(gym.phase != .idle)
        if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
    }
}
