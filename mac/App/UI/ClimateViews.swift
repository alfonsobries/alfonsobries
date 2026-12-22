import SwiftUI

struct ClimateCard: View {
    @Bindable var store: ClimateStore
    let open: (String) -> Void
    @AppStorage(MainUnit.key) private var main = ""
    @State private var showsAll = false

    var body: some View {
        let shown = showsAll ? store.units : MainUnit.shown(store.units, main: main)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Aires").font(.headline)
                if let outdoor = store.outdoor { Text("Afuera \(Format.temperature(outdoor))").font(.subheadline).foregroundStyle(.secondary) }
                Spacer()
                if store.onCount > 1 { Button("Apagar todos") { store.turnAllOff() }.buttonStyle(.borderless).font(.subheadline) }
            }
            if !store.isConfigured {
                Text("La cuenta de Carrier no está configurada.").foregroundStyle(.secondary)
            } else if store.units.isEmpty {
                if let failure = store.failure {
                    HStack {
                        Text(failure).foregroundStyle(.secondary)
                        Spacer()
                        Button("Reintentar") { Task { await store.refresh() } }
                    }
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                }
            }
            ForEach(shown) { unit in ClimateRow(store: store, unit: unit) { open(unit.id) } }
            if showsAll || shown.count < store.units.count {
                let rest = store.units.count - shown.count
                Button { withAnimation(.snappy) { showsAll.toggle() } } label: {
                    HStack {
                        Text(showsAll ? "Ver menos" : rest == 1 ? "Otro apagado" : "Otros \(rest) apagados")
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).rotationEffect(.degrees(showsAll ? 180 : 0))
                    }
                    .font(.subheadline).foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
            if store.isStale, store.failure != nil, !store.units.isEmpty {
                Label("Sin conexión. Ves lo último guardado.", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .panelCard()
    }
}

/// The air conditioner next to this Mac: always in sight, the rest only while on.
enum MainUnit {
    static let key = "aire-principal"

    static func id(_ units: [ClimateUnit], main: String) -> String? {
        units.contains { $0.id == main } ? main : units.first { $0.name.localizedStandardContains("oficina") }?.id
    }

    static func shown(_ units: [ClimateUnit], main: String) -> [ClimateUnit] {
        let first = id(units, main: main)
        let some = units.filter { $0.id == first } + units.filter { $0.id != first && $0.isOn }
        return some.isEmpty ? Array(units.prefix(1)) : some
    }
}

private struct ClimateRow: View {
    let store: ClimateStore
    let unit: ClimateUnit
    let open: () -> Void

    var body: some View {
        PanelRow(icon: icon, tint: unit.isOn ? ClimateLabel.color(unit.state?.mode ?? "") : .secondary, title: unit.name, detail: detail, open: open) {
            if unit.online, let state = unit.state {
                if state.power { TemperatureStepper(store: store, unit: unit, state: state) }
                Toggle(unit.name, isOn: Binding { state.power } set: { store.setPower(unit, $0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
        .disabled(!unit.online)
        .animation(.snappy, value: unit)
    }

    private var icon: String { unit.isOn ? ClimateLabel.mode(unit.state?.mode ?? "").icon : "air.conditioner.horizontal" }

    private var detail: String {
        guard unit.online, let state = unit.state else { return "Sin conexión" }
        return state.indoorTemperature.map { "Adentro \(Format.temperature($0))" } ?? (state.power ? "Prendido" : "Apagado")
    }
}

private struct TemperatureStepper: View {
    let store: ClimateStore
    let unit: ClimateUnit
    let state: ClimateUnit.State
    var isLarge = false

    var body: some View {
        HStack(spacing: isLarge ? 18 : 2) {
            step("minus", "Bajar", -1)
            Text(Format.temperature(state.targetTemperature))
                .font(isLarge ? .system(size: 44, weight: .semibold, design: .rounded) : .body.weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText(value: state.targetTemperature))
                .frame(minWidth: isLarge ? 120 : 38)
            step("plus", "Subir", 1)
        }
    }

    private func step(_ icon: String, _ label: String, _ direction: Double) -> some View {
        let target = unit.capabilities.clamp(state.targetTemperature + direction * unit.capabilities.step)
        return Button {
            withAnimation(.snappy) { store.change(unit.id, ["target_temperature": .double(target)]) { $0.targetTemperature = target } }
        } label: {
            Image(systemName: icon).font(isLarge ? .title3.weight(.semibold) : .caption.weight(.bold))
                .frame(width: isLarge ? 42 : 24, height: isLarge ? 42 : 24).background(.quaternary, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(target == state.targetTemperature)
        .accessibilityLabel("\(label) temperatura de \(unit.name)")
    }
}

/// One unit with everything it can do.
struct UnitPage: View {
    @Bindable var store: ClimateStore
    let id: String
    let back: () -> Void
    @AppStorage(MainUnit.key) private var main = ""

    var body: some View {
        if let unit = store.unit(id), let state = unit.state {
            let limits = unit.capabilities
            PageHeader(title: unit.name, back: back) {
                Toggle(unit.name, isOn: Binding { state.power } set: { store.setPower(unit, $0) }).labelsHidden().toggleStyle(.switch)
            }
            VStack(spacing: 14) {
                VStack(spacing: 2) {
                    TemperatureStepper(store: store, unit: unit, state: state, isLarge: true)
                    if let indoor = state.indoorTemperature { Text("Adentro \(Format.temperature(indoor))").foregroundStyle(.secondary) }
                }
                HStack(spacing: 6) {
                    ForEach(limits.modes, id: \.self) { key in
                        let isSelected = key == state.mode
                        Button { store.change(id, ["mode": .string(key)]) { $0.mode = key } } label: {
                            VStack(spacing: 4) {
                                Image(systemName: ClimateLabel.mode(key).icon).frame(height: 18)
                                Text(ClimateLabel.mode(key).name).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(isSelected ? AnyShapeStyle(ClimateLabel.color(key)) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 11))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                Grid(alignment: .leading, verticalSpacing: 10) {
                    choice("Velocidad", state.fanSpeed, limits.fanSpeeds, ClimateLabel.fan) { key in store.change(id, ["fan_speed": .string(key)]) { $0.fanSpeed = key } }
                    if limits.swings.count > 1 {
                        choice("Dirección del aire", state.swing, limits.swings, ClimateLabel.swing) { key in store.change(id, ["swing": .string(key)]) { $0.swing = key } }
                    }
                    if limits.eco { toggle("Ahorro", state.eco) { on in store.change(id, ["eco": .bool(on)]) { $0.eco = on; if on { $0.turbo = false } } } }
                    if limits.turbo { toggle("Turbo", state.turbo) { on in store.change(id, ["turbo": .bool(on)]) { $0.turbo = on; if on { $0.eco = false } } } }
                    toggle("Modo dormir", state.sleep) { on in store.change(id, ["sleep": .bool(on)]) { $0.sleep = on } }
                }
            }
            .panelCard()
            .disabled(!state.power).opacity(state.power ? 1 : 0.5)
            HStack {
                Text("Siempre a la vista en esta Mac")
                Spacer()
                Toggle("Siempre a la vista en esta Mac", isOn: Binding { MainUnit.id(store.units, main: main) == id } set: { main = $0 ? id : "" }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .panelCard()
            if let problem = store.problem { ProblemNote(text: problem) { store.problem = nil } }
        } else {
            PageHeader(title: "Aires", back: back) {}
            Text("Este aire dejó de responder.").foregroundStyle(.secondary).panelCard()
        }
    }

    private func choice(_ title: String, _ value: String, _ options: [String], _ name: @escaping (String) -> String, _ choose: @escaping (String) -> Void) -> some View {
        GridRow {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Picker(title, selection: Binding { value } set: { choose($0) }) { ForEach(options, id: \.self) { Text(name($0)).tag($0) } }.labelsHidden().fixedSize().gridColumnAlignment(.trailing)
        }
    }

    private func toggle(_ title: String, _ value: Bool, _ change: @escaping (Bool) -> Void) -> some View {
        GridRow {
            Text(title)
            Toggle(title, isOn: Binding { value } set: { change($0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

struct ProblemNote: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
            Spacer()
            Button("Cerrar aviso", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }
}
