import SwiftUI

/// Five minutes before. Putting it off is one click, once.
struct PlantNotice: View {
    let plants: PlantGuard
    let store: PlantStore
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Toca regar en \(minutes) min", systemImage: "drop.fill").font(.headline).monospacedDigit()
                Spacer()
                Button("Ocultar aviso", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Text(store.due(at: plants.now).map(\.name).formatted(.list(type: .and).locale(Format.locale))).foregroundStyle(.secondary)
            if store.canDelay(plants.now) {
                HStack {
                    Text("Retrasar una vez")
                    Spacer()
                    ForEach(Plants.delays, id: \.self) { minutes in
                        Button(minutes == 60 ? "1 hora" : "\(minutes) min") { store.delay(minutes); close() }
                    }
                }
            }
        }
        .frame(width: 340).modifier(NoticeStyle())
    }

    private var minutes: Int {
        guard case let .soon(at) = plants.phase else { return 0 }
        return max(1, Int((at.timeIntervalSince(plants.now) / 60).rounded(.up)))
    }
}

/// Fills the screens with what to water and how much.
struct PlantLock: View {
    let plants: PlantGuard
    let store: PlantStore
    let isMain: Bool

    var body: some View {
        ZStack {
            Backdrop()
            if isMain {
                VStack(spacing: 34) {
                    Text(plants.phase == .checkIn ? "¿Ya las regaste?" : "Hora de regar").font(.system(size: 52, weight: .light, design: .rounded))
                    VStack(spacing: 12) {
                        ForEach(Array(store.due(at: plants.now).enumerated()), id: \.offset) { _, plant in row(plant) }
                    }
                    .frame(width: 560)
                    if plants.phase == .checkIn {
                        Button("Ya las regué") { store.answer(.done) }.controlSize(.extraLarge).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        Text(clock).font(.system(size: 80, weight: .ultraLight, design: .rounded).monospacedDigit()).contentTransition(.numericText(countsDown: true)).accessibilityLabel("Tiempo restante")
                    }
                }
            } else {
                Text(clock).font(.system(size: 64, weight: .thin, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .environment(\.colorScheme, .dark).tint(.blue)
    }

    private func row(_ plant: Plant) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "leaf.fill").font(.title2).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 4) {
                Text(plant.name).font(.title2.weight(.semibold))
                if let note = plant.note { Text(note).font(.title3).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(plant.amountText).font(.title2.weight(.semibold)).foregroundStyle(.blue)
        }
        .padding(20).background(.white.opacity(0.07), in: .rect(cornerRadius: 18))
    }

    private var clock: String {
        guard case let .locked(until) = plants.phase else { return "0:00" }
        let seconds = max(0, Int(until.timeIntervalSince(plants.now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct PlantsCard: View {
    let plants: PlantGuard
    let store: PlantStore
    let open: () -> Void

    var body: some View {
        let isDue = !store.due(at: plants.now).isEmpty
        PanelRow(icon: isDue ? "drop.fill" : "leaf.fill", tint: isDue ? .blue : .secondary, title: "Plantas", detail: detail, open: open) {}
            .panelCard()
    }

    private var detail: String {
        if store.routine.plants.isEmpty { return "Aún no hay plantas" }
        let due = store.due(at: plants.now)
        if !due.isEmpty {
            let names = due.map(\.name).formatted(.list(type: .and).locale(Format.locale))
            if case let .soon(at) = plants.phase { return "A las \(BlockText.time(at)): \(names)" }
            return "Falta regar: \(names)"
        }
        return store.today(plants.now)?.outcome == .done ? "Regadas hoy" : "Hoy no toca"
    }
}

struct PlantsPage: View {
    let plants: PlantGuard
    @Bindable var store: PlantStore
    let back: () -> Void
    @State private var name = ""

    var body: some View {
        PageHeader(title: "Plantas", back: back) {
            // Watering early is fine; while the Mac is covered it has its own button.
            if !store.due(at: plants.now).isEmpty, plants.phase == .idle || plants.phase == .announce { Button("Ya las regué") { store.answer(.done) } }
        }
        ScrollView {
            VStack(spacing: 10) {
                ForEach(store.routine.plants.indices, id: \.self) { index in
                    PlantEditor(plant: store.routine.plants[index]) { plant in edit { $0.plants[index] = plant } } delete: { edit { $0.plants.remove(at: index) } }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
        HStack {
            TextField("Agregar planta", text: $name).textFieldStyle(.roundedBorder).onSubmit(add)
            Button("Agregar", action: add).disabled(name.trimmed.isEmpty)
        }
        VStack(spacing: 10) {
            HStack {
                Text("Cubrir esta Mac")
                Spacer()
                Toggle("Cubrir esta Mac", isOn: Binding { plants.isOn } set: { plants.turn($0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            HStack {
                Text("Desde")
                Spacer()
                Picker("Desde", selection: Binding { store.routine.start } set: { value in edit { $0.start = value } }) {
                    ForEach(Set(stride(from: 6 * 60, to: 17 * 60, by: 30)).union([store.routine.start]).sorted(), id: \.self) { Text(BlockText.time($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        }
        .panelCard().disabled(plants.phase != .idle)
        if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
    }

    private func add() {
        let name = name.trimmed
        guard !name.isEmpty else { return }
        edit { $0.plants.append(Plant(name: name, weekdays: [0], amount: 500, since: Routine.key(.now))) }
        self.name = ""
    }

    private func edit(_ change: (inout Plants) -> Void) {
        var routine = store.routine
        change(&routine)
        Task { await store.save(routine) }
    }
}

private struct PlantEditor: View {
    let plant: Plant
    let change: (Plant) -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(plant.name).fontWeight(.medium)
                Spacer()
                Picker("Agua para \(plant.name)", selection: Binding { plant.amount } set: { amount in edit { $0.amount = amount } }) {
                    ForEach(Set([100, 200, 300, 400, 500, 750, 1000, 1500, 2000, 3000]).union([plant.amount]).sorted(), id: \.self) { amount in
                        Text(Plant(name: "", weekdays: [], amount: amount, since: "").amountText).tag(amount)
                    }
                }
                .labelsHidden().fixedSize()
                Menu("Más", systemImage: "ellipsis") { Button("Quitar", role: .destructive, action: delete) }.labelStyle(.iconOnly).menuIndicator(.hidden).buttonStyle(.borderless).fixedSize()
            }
            if let note = plant.note { Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            WeekdayPicker(weekdays: plant.weekdays, tint: .blue) { days in edit { $0.weekdays = days } }
        }
        .panelCard()
    }

    private func edit(_ edit: (inout Plant) -> Void) {
        var plant = plant
        edit(&plant)
        change(plant)
    }
}
