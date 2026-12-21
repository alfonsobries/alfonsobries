import AppKit
import SwiftUI

/// Shows on this Mac what the gym asks for at each moment: the morning notice,
/// the warnings, and the cover until it is answered.
@Observable
final class GymGuard {
    static let shared = GymGuard()
    /// Off until somebody turns it on in the panel; `--desbloquear` turns it off.
    nonisolated static let key = "gym-here"

    private(set) var now = Date.now
    private(set) var phase = Routine.Phase.idle
    /// After the answer the cover stays a moment to celebrate it.
    private(set) var celebration: RoutineDay.Outcome?
    private(set) var isOn = UserDefaults.standard.bool(forKey: GymGuard.key)

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var warned: Set<String> = []
    @ObservationIgnored private let shield = Shield()
    @ObservationIgnored private let corner = CornerPanel()
    @ObservationIgnored private var cancelWindow: NSWindow?

    var store: RoutineStore? { Session.shared.home?.gym }
    var isCovering: Bool { shield.isShown }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func turn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.key)
        check()
    }

    func answer(_ outcome: RoutineDay.Outcome) {
        celebration = outcome
        store?.answer(outcome)
        check()
    }

    func endCelebration() {
        celebration = nil
        check()
    }

    private func check() {
        now = .now
        tick += 1
        let isOn = UserDefaults.standard.bool(forKey: Self.key)
        if isOn != self.isOn { self.isOn = isOn }

        guard isOn, let store else {
            celebration = nil
            show(.idle, nil)
            return
        }
        // Another device may have answered or moved it.
        if tick % (phase == .idle ? 60 : 10) == 1 { Task { await store.refresh() } }

        let phase = store.phase(at: now)
        if case .locked = phase, store.today(now)?.startedAt == nil { store.change(now) { $0.startedAt = .now } }
        show(phase, store)
    }

    private func show(_ phase: Routine.Phase, _ store: RoutineStore?) {
        let before = self.phase
        if phase != before { self.phase = phase }

        guard let store, !phase.isCovering, celebration == nil else {
            if let store {
                corner.hide()
                closeCancel()
                shield.show { LockView(gym: self, store: store, isMain: $0) }
            } else {
                shield.hide()
                corner.hide()
                closeCancel()
            }
            return
        }
        shield.hide()

        switch phase {
        case .morning:
            if before != phase || !corner.isShown { corner.show(MorningNotice(gym: self, store: store)) }
        case let .warning(minutes, _):
            if warned.insert("\(Routine.key(now))-\(minutes)").inserted {
                corner.show(WarningNotice(gym: self) { [weak self] in self?.openCancel() } close: { [corner] in corner.hide() }, for: .seconds(45))
            }
        case .idle, .locked, .checkIn:
            if before != phase { corner.hide(); closeCancel() }
        }
    }

    // MARK: - Cancelling

    func openCancel() {
        guard let store else { return }
        corner.hide()
        closeCancel()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Cancelar el gimnasio de hoy"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CancelView(store: store) { [weak self] in self?.closeCancel() })
        window.center()
        cancelWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func closeCancel() {
        cancelWindow?.close()
        cancelWindow = nil
    }
}

/// A notice in the corner that never takes the keyboard.
final class CornerPanel {
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?
    var isShown: Bool { panel != nil }

    func show(_ view: some View, for time: Duration? = nil) {
        hide()
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        if let screen = NSScreen.main?.visibleFrame { panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - size.width - 6, y: screen.maxY - 4)) }
        panel.orderFrontRegardless()
        NSSound(named: "Glass")?.play()
        self.panel = panel
        if let time {
            hiding = Task { [weak self] in
                try? await Task.sleep(for: time)
                if !Task.isCancelled { self?.hide() }
            }
        }
    }

    func hide() {
        hiding?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Covers every display and keeps the Mac awake, so what runs behind goes on.
final class Shield {
    private final class Window: NSWindow {
        // Borderless windows can't be typed in unless they say so.
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    private var windows: [NSWindow] = []
    private var screens: [NSRect] = []
    private var activity: NSObjectProtocol?
    var isShown: Bool { !windows.isEmpty }

    /// Called every second while it has to be there: puts back whatever moved.
    func show(_ view: (_ isMain: Bool) -> some View) {
        if screens != NSScreen.screens.map(\.frame) || windows.isEmpty { build(view) }
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "La pantalla está en pausa y el trabajo sigue") }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        // Some of these are only valid together; AppKit raises otherwise.
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableAppleMenu, .disableProcessSwitching, .disableHideApplication, .disableForceQuit, .disableSessionTermination]
        for window in windows where !window.isVisible { window.orderFrontRegardless() }
        if windows.first?.isKeyWindow == false { windows.first?.makeKeyAndOrderFront(nil) }
    }

    func hide() {
        guard isShown else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        screens = []
        NSApp.presentationOptions = []
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func build(_ view: (Bool) -> some View) {
        let old = windows
        let main = NSScreen.main ?? NSScreen.screens.first
        screens = NSScreen.screens.map(\.frame)
        windows = NSScreen.screens.sorted { first, _ in first == main }.map { screen in
            let window = Window(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = NSHostingView(rootView: view(screen == main))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        old.forEach { $0.orderOut(nil) }
    }
}
