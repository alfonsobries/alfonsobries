import FamilyControls
import Foundation

/// The gym on this phone: keeps the pause of its apps in step with the days
/// every device shares.
@Observable
final class GymPhone {
    static let shared = GymPhone()

    private(set) var selection = GymBlock.load().selection
    var problem: String?
    @ObservationIgnored private var current: (id: Int, store: RoutineStore)?

    /// Only Alfonso's.
    var store: RoutineStore? {
        guard let api = Session.shared.api, let person = Session.shared.person, person.member == .alfonso else { return nil }
        if let current, current.id == person.id { return current.store }
        let store = RoutineStore(name: "gimnasio", standard: .gym, api: api, cache: DiskCache(name: "apps-\(person.id)"))
        store.changed = { [weak self, weak store] in if let store { self?.follow(store) } }
        current = (person.id, store)
        return store
    }

    /// Reads what other devices did. True when it changed something here.
    @discardableResult
    func refresh() async -> Bool {
        guard let store else { return false }
        GymBlock.apply()
        // The extension may have started it with the app closed.
        if let started = GymBlock.load().today(at: .now)?.startedAt, store.today()?.startedAt == nil {
            store.change { $0.startedAt = started }
        }
        let before = store.today()
        await store.refresh()
        return store.today() != before
    }

    func choose(_ selection: FamilyActivitySelection) {
        var state = GymBlock.load()
        guard !state.isCovering(at: .now) else { return }
        let old = state
        state.selection = selection
        GymBlock.save(state)
        if let reason = BlockText.problem(with: Blocking.load()) {
            GymBlock.save(old)
            problem = reason
            return
        }
        self.selection = selection
        if let store { follow(store) }
        watch()
    }

    private func follow(_ store: RoutineStore) {
        var state = GymBlock.load()
        var routine = store.routine
        // The extensions only need the hours.
        routine.phrases = nil
        routine.emergency = nil
        var today = store.today()
        if today?.outcome == nil, let started = state.today(at: .now)?.startedAt, today?.startedAt == nil {
            today = today ?? RoutineDay(day: Routine.key(.now))
            today?.startedAt = started
        }
        let needsWatch = state.routine != routine || state.day?.startMinutes != today?.startMinutes || state.day?.outcome != today?.outcome
        state.routine = routine
        state.day = today
        GymBlock.save(state)
        GymBlock.apply()
        if needsWatch { watch() }
    }

    private func watch() {
        guard AuthorizationCenter.shared.authorizationStatus == .approved else { return }
        do {
            try GymBlock.monitor()
        } catch {
            problem = "El sistema no aceptó el horario: \(error.localizedDescription)"
        }
    }
}
