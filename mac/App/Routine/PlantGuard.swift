import AppKit
import SwiftUI

/// Tells when the plants need water and covers this Mac while they get it.
@Observable
final class PlantGuard {
    static let shared = PlantGuard()
    nonisolated static let key = "plants-here"

    private(set) var now = Date.now
    private(set) var phase = Plants.Phase.idle
    private(set) var isOn = UserDefaults.standard.bool(forKey: PlantGuard.key)

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var told: Date?
    @ObservationIgnored private let shield = Shield()
    @ObservationIgnored private let corner = CornerPanel()

    var store: PlantStore? { Session.shared.home?.plants }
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

    private func check() {
        now = .now
        tick += 1
        let isOn = UserDefaults.standard.bool(forKey: Self.key)
        if isOn != self.isOn { self.isOn = isOn }
        // The gym covers first; the plants wait for it.
        guard isOn, let store, !GymGuard.shared.isCovering else { return clear() }
        if tick % (phase == .idle ? 60 : 10) == 1 { Task { await store.refresh() } }

        var phase = store.phase(at: now)
        if phase == .announce, isSomebodyHere {
            let minute = store.routine.coverMinute(from: now)
            store.change(now) { $0.startMinutes = minute; $0.isSeen = true }
            phase = store.phase(at: now)
        }
        if phase.isCovering, store.today(now)?.startedAt == nil {
            store.change(now) { $0.startedAt = .now }
            phase = store.phase(at: now)
        }
        if phase != self.phase { self.phase = phase }

        if phase.isCovering {
            corner.hide()
            shield.show { PlantLock(plants: self, store: store, isMain: $0) }
            return
        }
        shield.hide()
        if case let .soon(at) = phase {
            if at.timeIntervalSince(now) > TimeInterval(Plants.notice * 60 + 60) {
                corner.hide()
            } else if told != at {
                told = at
                corner.show(PlantNotice(plants: self, store: store) { [corner] in corner.hide() })
            }
        } else {
            corner.hide()
        }
    }

    private func clear() {
        if phase != .idle { phase = .idle }
        shield.hide()
        corner.hide()
        told = nil
    }

    /// Covering an empty chair waters nothing.
    private var isSomebodyHere: Bool {
        guard let any = CGEventType(rawValue: ~0) else { return true }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) < 120
    }
}
